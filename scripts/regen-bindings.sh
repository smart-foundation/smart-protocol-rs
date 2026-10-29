#!/bin/sh
#
# regen-bindings.sh — release script for candidate fix (a): PRE-GENERATED
# capnp bindings, committed to the repository, so the PUBLISHED crate never
# invokes an external `capnp` compiler.
#
# What it does
#   1. preflight: checks the tool triad (system `capnp` 1.4.0 + capnpc 0.27.x
#      from Cargo.toml), the schema tree and the crate's feature map;
#   2. inventory: maps every schema file to its `schema-*` feature, computes
#      the transitive import graph and the feature gate each generated module
#      needs (a module is compiled when its own family is enabled OR when an
#      enabled family imports it, directly or transitively);
#   3. generates the capnp bindings for EVERY schema family into the target
#      directory, in batches, with `-j6`;
#   4. emits the per-feature `#[cfg(feature = "schema-<family>")]` module tree
#      that `lib.rs` would include;
#   5. measures the tree (bytes + lines);
#   6. prints the exact `Cargo.toml` / `build.rs` / `lib.rs` patch the
#      follow-up change would apply — it does NOT apply it.
#
# What it does NOT do
#   It never writes to `build.rs`, `lib.rs`, `Cargo.toml` or any tracked file.
#   Every artifact lands under the target directory.
#
# Assumptions
#   * `capnp` 1.4.0 is installed and on PATH (the crate's declared triad:
#     capnp binary 1.4.0, capnpc crate 0.27.0, capnp runtime crate 0.27.2).
#     A different binary version is reported but not fatal.
#   * The canonical schema tree is the contract repo's `schema/` directory
#     (override with $SMART_SCHEMA_DIR).
#   * POSIX sh only; no bashisms. Builds run one crate at a time with -j6
#     (this box OOMs on workspace-wide or all-features builds).
#
# Usage
#   scripts/regen-bindings.sh [OUT_DIR]
#
#   OUT_DIR defaults to target/generated-bindings (git-ignored, never
#   committed in this pass).
#
# Environment
#   SMART_SCHEMA_DIR   canonical schema tree (default: ../smart-protocol-official/schema)
#   BATCH_SIZE         schema families per cargo invocation (default: 12)
#   JOBS               cargo parallelism (default: 6)
#   CARGO_TARGET_DIR   cargo target dir (default: $OUT_DIR/cargo-target)

set -eu

REPO_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
OUT_DIR=${1:-"$REPO_DIR/target/generated-bindings"}
SCHEMA_DIR=${SMART_SCHEMA_DIR:-"$REPO_DIR/../smart-protocol-official/schema"}
CARGO_TARGET_DIR=${CARGO_TARGET_DIR:-"$OUT_DIR/cargo-target"}
BATCH_SIZE=${BATCH_SIZE:-12}
JOBS=${JOBS:-6}
export CARGO_TARGET_DIR

BINDINGS_DIR="$OUT_DIR/bindings"
WORK_DIR="$OUT_DIR/.work"
CONTRACT_DIR="$OUT_DIR/contract"
FOUNDATION="abi capability cli types"

say() { printf '%s\n' "$*"; }
rule() { say "------------------------------------------------------------"; }

# ── 0. preflight ───────────────────────────────────────────────────────────
rule
say "regen-bindings.sh — pre-generated capnp bindings"
rule
say "repo          : $REPO_DIR"
say "schema tree   : $SCHEMA_DIR"
say "output        : $OUT_DIR"
say "batch size    : $BATCH_SIZE   jobs: $JOBS"

if ! command -v capnp >/dev/null 2>&1; then
    say "FATAL: the system \`capnp\` compiler is not on PATH (need 1.4.0)."
    exit 1
fi
CAPNP_VERSION=$(capnp --version 2>&1 || true)
CAPNP_VERSION_NUM=$(printf '%s' "$CAPNP_VERSION" | sed -n 's/.*version \([0-9][0-9.]*\).*$/\1/p')
say "capnp binary  : $CAPNP_VERSION"
case "$CAPNP_VERSION_NUM" in
    "1.4.0") : ;;
    *) say "WARNING: expected capnp 1.4.0; the crate's build.rs records the binary version in every generated file." ;;
esac

if [ ! -d "$SCHEMA_DIR" ]; then
    say "FATAL: schema tree not found: $SCHEMA_DIR (set \$SMART_SCHEMA_DIR)"
    exit 1
fi

CAPNPC_VERSION=$(sed -n 's/^capnpc[[:space:]]*=[[:space:]]*"\([^"]*\)".*$/\1/p' "$REPO_DIR/Cargo.toml" | head -1)
CAPNP_RUNTIME=$(sed -n 's/^capnp[[:space:]]*=[[:space:]]*{[^}]*version[[:space:]]*=[[:space:]]*"\([^"]*\)".*$/\1/p' "$REPO_DIR/Cargo.toml" | head -1)
say "capnpc crate  : $CAPNPC_VERSION   capnp runtime crate: $CAPNP_RUNTIME"

# The codegen path is the crate's OWN build.rs: it drives the system `capnp`
# binary through the `capnpc` crate declared in Cargo.toml. The standalone
# `capnpc-rust` plugin binary is NOT used: its version can differ from the
# declared capnpc crate, and the generated code would then differ from what
# the crate ships.
say "codegen path  : crate build.rs (capnpc crate $CAPNPC_VERSION + system capnp 1.4.0)"

if [ "${SKIP_GENERATE:-0}" = "1" ]; then
    mkdir -p "$BINDINGS_DIR" "$WORK_DIR" "$CONTRACT_DIR"
    say "SKIP_GENERATE=1: reusing the bindings already in $BINDINGS_DIR"
else
    rm -rf "$OUT_DIR"
    mkdir -p "$BINDINGS_DIR" "$WORK_DIR" "$CONTRACT_DIR"
fi

# ── 1. inventory: features, files, import graph, gates ─────────────────────
rule
say "1. inventory"

sed -n 's/^schema-\([a-z0-9-]*\)[[:space:]]*=[[:space:]]*\[\].*$/\1/p' "$REPO_DIR/Cargo.toml" \
    | sort -u > "$WORK_DIR/features.txt"

cat > "$WORK_DIR/inventory.awk" <<'AWK_EOF'
# usage: awk -v foundation="abi capability cli types" -v featfile=FILE -f inventory.awk <schema files...>
BEGIN {
    split(foundation, f, " ")
    for (i in f) is_foundation[f[i]] = 1

    while ((getline line < featfile) > 0) {
        stem = line
        gsub(/-/, "_", stem)
        if (stem != "") {
            feature_of[stem] = line
            has_feature[stem] = 1
        }
    }
    close(featfile)

    for (i = 1; i < ARGC; i++) {
        path = ARGV[i]
        stem = path
        sub(/^.*\//, "", stem)
        sub(/\.capnp$/, "", stem)
        all[stem] = 1
        while ((getline line < path) > 0) {
            sub(/#.*/, "", line)
            if (match(line, /import[ \t]+"[^"]+"/)) {
                imp = substr(line, RSTART, RLENGTH)
                sub(/^import[ \t]+"/, "", imp)
                sub(/"$/, "", imp)
                sub(/\.capnp$/, "", imp)
                gsub(/-/, "_", imp)
                if (imp != "" && imp != stem) adj[stem] = adj[stem] " " imp
            }
        }
        close(path)
    }

    # transitive closure of every family
    for (d in all) {
        if (!(d in has_feature)) continue
        gen++
        head = 0; tail = 0
        queue[tail++] = d
        seen[d, gen] = 1
        out = ""
        while (head < tail) {
            cur = queue[head++]
            n = split(adj[cur], parts, " ")
            for (i = 1; i <= n; i++) {
                p = parts[i]
                if (p != "" && !((p, gen) in seen)) {
                    seen[p, gen] = 1
                    queue[tail++] = p
                    out = out (out == "" ? "" : " ") p
                }
            }
        }
        closure[d] = out
    }

    # gates: a module is compiled when its own family is enabled OR when an
    # enabled family imports it (directly or transitively).
    for (s in all) {
        if (s in is_foundation) {
            print "foundation|" s "||"
            continue
        }
        gate = ""
        kind = "dependent"
        feature = ""
        if (s in has_feature) {
            kind = "family"
            feature = feature_of[s]
            gate = feature
        }
        for (d in all) {
            if (!(d in has_feature)) continue
            if (d == s) continue
            if (index(" " closure[d] " ", " " s " ") > 0) {
                gate = gate (gate == "" ? "" : " ") feature_of[d]
            }
        }
        if (gate == "") kind = "unreachable"
        print kind "|" s "|" feature "|" gate
    }

    # features with no schema file
    for (s in has_feature) {
        if (!(s in all)) print "dangling|" s "|" feature_of[s] "|"
    }
}
AWK_EOF

SCHEMA_FILES=""
for f in "$SCHEMA_DIR"/*.capnp; do
    SCHEMA_FILES="$SCHEMA_FILES $f"
done
# shellcheck disable=SC2086
awk -v foundation="$FOUNDATION" -v featfile="$WORK_DIR/features.txt" \
    -f "$WORK_DIR/inventory.awk" $SCHEMA_FILES | sort > "$WORK_DIR/inventory.tsv"

FAMILY_COUNT=$(awk -F'|' '$1=="family"{n++} END{print n+0}' "$WORK_DIR/inventory.tsv")
DEPENDENT_COUNT=$(awk -F'|' '$1=="dependent"{n++} END{print n+0}' "$WORK_DIR/inventory.tsv")
UNREACHABLE_COUNT=$(awk -F'|' '$1=="unreachable"{n++} END{print n+0}' "$WORK_DIR/inventory.tsv")
DANGLING_COUNT=$(awk -F'|' '$1=="dangling"{n++} END{print n+0}' "$WORK_DIR/inventory.tsv")
SCHEMA_COUNT=$(ls "$SCHEMA_DIR"/*.capnp | wc -l | tr -d ' ')

say "schema files   : $SCHEMA_COUNT"
say "feature families: $FAMILY_COUNT"
say "dependent schemas (no feature, imported by a family): $DEPENDENT_COUNT"
say "unreachable schemas (no feature, imported by nobody): $UNREACHABLE_COUNT"
say "dangling features (feature without a schema file): $DANGLING_COUNT"
if [ "$DANGLING_COUNT" -gt 0 ]; then
    say "  dangling:"
    awk -F'|' '$1=="dangling"{printf "    schema-%s (no %s.capnp in the tree)\n", $3, $2}' "$WORK_DIR/inventory.tsv"
fi
if [ "$UNREACHABLE_COUNT" -gt 0 ]; then
    say "  unreachable (a permanent feature or an explicit exclusion is a follow-up decision):"
    awk -F'|' '$1=="unreachable"{printf "    %s\n", $2}' "$WORK_DIR/inventory.tsv"
fi

# ── 2. generate the bindings, in batches ───────────────────────────────────
rule
say "2. generate bindings (cargo build -j$JOBS, one crate at a time)"

batch_no=0
batch_features=""
batch_stems=""
if [ "${SKIP_GENERATE:-0}" != "1" ]; then
flush_batch() {
    [ -n "$batch_features" ] || return 0
    batch_no=$((batch_no + 1))
    log="$WORK_DIR/batch-$batch_no.log"
    say "  batch $batch_no: $batch_features"
    out_dir=$(cargo build --offline --locked -j"$JOBS" --no-default-features \
        --features "$batch_features" --message-format=json 2>"$log" \
        | sed -n 's/.*"reason":"build-script-executed".*"out_dir":"\([^"]*\)".*/\1/p' | tail -1)
    if [ -z "$out_dir" ]; then
        say "FATAL: cargo build produced no OUT_DIR (batch $batch_no)"
        sed -n '1,40p' "$log"
        exit 1
    fi
    for generated in "$out_dir"/*_capnp.rs; do
        [ -f "$generated" ] || continue
        cp "$generated" "$BINDINGS_DIR/"
    done
    if [ -f "$out_dir/contract.rs" ]; then
        cp "$out_dir/contract.rs" "$CONTRACT_DIR/contract-batch-$batch_no.rs"
    fi
    batch_features=""
}

while IFS='|' read -r kind stem feature gate; do
    [ "$kind" = "family" ] || continue
    if [ -z "$batch_features" ]; then
        batch_features="std,schema-$feature"
    else
        batch_features="$batch_features,schema-$feature"
    fi
    if [ "$(printf '%s' "$batch_features" | tr ',' '\n' | wc -l | tr -d ' ')" -ge "$BATCH_SIZE" ]; then
        flush_batch
    fi
done < "$WORK_DIR/inventory.tsv"
flush_batch

# schemas that have no feature of their own: build them through a throwaway
# crate that carries temporary `schema-<stem>` features. The repository is
# untouched.
EXTRA_STEMS=$(awk -F'|' '$1=="unreachable" || $1=="dependent"{print $2}' "$WORK_DIR/inventory.tsv")
if [ -n "$EXTRA_STEMS" ]; then
    EXTRA_DIR="$WORK_DIR/extra"
    rm -rf "$EXTRA_DIR"
    mkdir -p "$EXTRA_DIR/src"
    cp "$REPO_DIR/build.rs" "$EXTRA_DIR/build.rs"
    {
        say '[package]'
        say 'name = "smart-protocol-regen-extra"'
        say 'version = "0.0.0"'
        say 'edition = "2021"'
        say 'publish = false'
        say ''
        say '[workspace]'
        say ''
        say '[lib]'
        say 'name = "smart_protocol_regen_extra"'
        say 'path = "src/lib.rs"'
        say ''
        say '[features]'
        say 'std = ["capnp/std", "capnp/alloc"]'
        say 'default = []'
        for stem in $EXTRA_STEMS; do
            say "schema-$stem = []"
        done
        say ''
        say '[dependencies]'
        say 'capnp = { version = "0.27.2", default-features = false, features = ["alloc"] }'
        say ''
        say '[build-dependencies]'
        say 'capnpc = "0.27.0"'
    } > "$EXTRA_DIR/Cargo.toml"
    : > "$EXTRA_DIR/src/lib.rs"
    extra_features=""
    for stem in $EXTRA_STEMS; do
        extra_features="$extra_features,schema-$stem"
    done
    say "  extra (no feature of their own): $extra_features"
    out_dir=$(cd "$EXTRA_DIR" && SMART_SCHEMA_DIR="$SCHEMA_DIR" cargo build --offline -j"$JOBS" \
        --no-default-features --features "std$extra_features" --message-format=json 2>"$WORK_DIR/extra.log" \
        | sed -n 's/.*"reason":"build-script-executed".*"out_dir":"\([^"]*\)".*/\1/p' | tail -1)
    if [ -z "$out_dir" ]; then
        say "FATAL: extra-schema build produced no OUT_DIR"
        sed -n '1,40p' "$WORK_DIR/extra.log"
        exit 1
    fi
    for generated in "$out_dir"/*_capnp.rs; do
        [ -f "$generated" ] || continue
        cp "$generated" "$BINDINGS_DIR/"
    done
    cp "$out_dir/contract.rs" "$CONTRACT_DIR/contract-extra.rs" 2>/dev/null || true
fi
fi

GENERATED_COUNT=$(ls "$BINDINGS_DIR"/*_capnp.rs 2>/dev/null | wc -l | tr -d ' ')
say "  generated binding files: $GENERATED_COUNT / $SCHEMA_COUNT"

# ── 3. emit the per-feature module tree ────────────────────────────────────
rule
say "3. emit the per-feature module tree"

{
    say "// @generated by scripts/regen-bindings.sh — DO NOT EDIT."
    say "// triad: capnp $CAPNP_VERSION_NUM | capnpc $CAPNPC_VERSION | capnp runtime $CAPNP_RUNTIME"
    say "//"
    say "// Every schema family is a module gated by its own feature. A module is"
    say "// ALSO compiled when an enabled family imports it (directly or through"
    say "// another schema): the transitive import graph is resolved here, so"
    say "// --no-default-features --features schema-network compiles the network"
    say "// family and exactly the schemas it needs — nothing else."
    say ""
    say "pub mod schema {"
    say "    #![allow(missing_docs)]"
    say "    #![allow(clippy::all)]"
    while IFS='|' read -r kind stem feature gate; do
        module="${stem}_capnp"
        case "$kind" in
            foundation)
                say "    // foundation — always compiled (never feature-gated)"
                say "    pub mod $module { include!(\"bindings/$module.rs\"); }"
                ;;
            family|dependent)
                if [ -n "$gate" ]; then
                    attrs=""
                    count=0
                    for g in $gate; do
                        if [ "$count" -gt 0 ]; then attrs="$attrs, "; fi
                        attrs="$attrs$(printf 'feature = "schema-%s"' "$g")"
                        count=$((count + 1))
                    done
                    if [ "$count" -eq 1 ]; then
                        say "    #[cfg($attrs)]"
                    else
                        say "    #[cfg(any($attrs))]"
                    fi
                else
                    say "    // UNREACHABLE: no feature enables this schema yet"
                fi
                say "    pub mod $module { include!(\"bindings/$module.rs\"); }"
                ;;
        esac
    done < "$WORK_DIR/inventory.tsv"
    say "}"
} > "$OUT_DIR/schema_modules.rs"

say "  wrote $OUT_DIR/schema_modules.rs"

# ── 4. measurements ────────────────────────────────────────────────────────
rule
say "4. measurements"

BINDINGS_BYTES=$(du -sb "$BINDINGS_DIR" 2>/dev/null | cut -f1 || echo 0)
if [ -z "$BINDINGS_BYTES" ]; then BINDINGS_BYTES=0; fi
BINDINGS_LINES=$(cat "$BINDINGS_DIR"/*.rs 2>/dev/null | wc -l | tr -d ' ')
TREE_BYTES=$(du -sb "$OUT_DIR/bindings" "$OUT_DIR/schema_modules.rs" 2>/dev/null | awk '{s+=$1} END{print s+0}')
SCHEMA_BYTES=$(du -sb "$SCHEMA_DIR" 2>/dev/null | cut -f1 || echo 0)
SCHEMA_LINES=$(cat "$SCHEMA_DIR"/*.capnp 2>/dev/null | wc -l | tr -d ' ')
TREE_LINES=$(cat "$BINDINGS_DIR"/*.rs "$OUT_DIR/schema_modules.rs" 2>/dev/null | wc -l | tr -d ' ')

say "bindings (89 families)      : $BINDINGS_BYTES bytes, $BINDINGS_LINES lines"
say "bindings + module tree      : $TREE_BYTES bytes, $TREE_LINES lines"
say "canonical schema tree       : $SCHEMA_BYTES bytes, $SCHEMA_LINES lines"
say "crates.io .crate limit      : 10485760 bytes (10 MiB)"

{
    printf 'stem\tkind\tfeature\tgate\tbytes\tlines\n'
    for f in "$BINDINGS_DIR"/*_capnp.rs; do
        [ -f "$f" ] || continue
        base=${f##*/}
        stem=${base%_capnp.rs}
        bytes=$(wc -c < "$f" | tr -d ' ')
        lines=$(wc -l < "$f" | tr -d ' ')
        row=$(awk -F'|' -v s="$stem" '$2==s{print $1 "\t" $3 "\t" $4; exit}' "$WORK_DIR/inventory.tsv")
        kind=$(printf '%s' "$row" | cut -f1)
        feats=$(printf '%s' "$row" | cut -f2)
        gate=$(printf '%s' "$row" | cut -f3)
        printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$stem" "$kind" "$feats" "$gate" "$bytes" "$lines"
    done
} > "$OUT_DIR/manifest.tsv"

say "  per-family inventory: $OUT_DIR/manifest.tsv"

# ── 5. the follow-up patch (printed, never applied) ────────────────────────
rule
say "5. follow-up patch (printed only — this script changes no tracked file)"

cat > "$WORK_DIR/transform.awk" <<'AWK_EOF'
{
    if ($0 == "        None => vec![") {
        print
        print "            manifest_dir.join(\"schema\"),"
        next
    }
    if ($0 == "    let binary_version = capnp_version(&binary);") {
        print "    // The published crate NEVER invokes the capnp compiler: the"
        print "    // pre-generated bindings ship in `src/generated/bindings/`."
        print "    // The `codegen` feature keeps build-time codegen available."
        print "    let binary_version = if codegen_enabled() {"
        print "        let version = capnp_version(&binary);"
        print "        compile(&binary, &schema_dir, &out_dir, &files, &version);"
        print "        post_process_dir(&out_dir);"
        print "        version"
        print "    } else {"
        print "        copy_pregenerated(&manifest_dir, &out_dir, &files);"
        print "        \"pre-generated\".to_string()"
        print "    };"
        getline; getline
        next
    }
    if ($0 ~ /^fn env\(key: &str\) -> String \{$/) {
        print "/// The `codegen` feature keeps the build-time capnp path available for"
        print "/// development against a working schema tree."
        print "fn codegen_enabled() -> bool {"
        print "    std::env::var_os(\"CARGO_FEATURE_CODEGEN\").is_some()"
        print "}"
        print ""
        print "/// Copy the PRE-GENERATED bindings of the compiled set into `out_dir`."
        print "/// The published crate needs no capnp compiler: the bindings ship in"
        print "/// `src/generated/bindings/`."
        print "fn copy_pregenerated(manifest_dir: &Path, out_dir: &Path, files: &[String]) {"
        print "    let bindings = manifest_dir.join(\"src/generated/bindings\");"
        print "    for file in files {"
        print "        let module = schema_module_name(file);"
        print "        let source = bindings.join(format!(\"{module}.rs\"));"
        print "        let target = out_dir.join(format!(\"{module}.rs\"));"
        print "        std::fs::copy(&source, &target).unwrap_or_else(|e| {"
        print "            panic!("
        print "                \"build.rs: no pre-generated binding for `{file}` at {}: {e}. \""
        print "                 \"Regenerate with scripts/regen-bindings.sh, or enable the \""
        print "                 \"`codegen` feature.\","
        print "                source.display()"
        print "            )"
        print "        });"
        print "    }"
        print "}"
        print ""
    }
    print
}
AWK_EOF

awk -f "$WORK_DIR/transform.awk" "$REPO_DIR/build.rs" > "$WORK_DIR/build.rs.proposed"
awk '
    { print }
    /^# ─── schema bindings/ && !done {
        print ""
        print "# ─── build-time codegen (development only) ─────────────────────"
        print "# The published crate never needs a capnp compiler: the bindings are"
        print "# pre-generated. This feature restores the build-time codegen path for"
        print "# development against a working schema tree."
        print "codegen = []"
        done = 1
    }
' "$REPO_DIR/Cargo.toml" > "$WORK_DIR/Cargo.toml.proposed"

cat > "$WORK_DIR/lib.rs.proposed" <<'LIB_EOF'
#![cfg_attr(not(feature = "std"), no_std)]

extern crate alloc;

include!("generated/schema_modules.rs");
include!("generated/contract.rs");

pub use schema::*;
pub use contract::*;
LIB_EOF

say ""
say "--- variant C (recommended): keep lib.rs, swap compile for copy in build.rs ---"
diff -u "$REPO_DIR/Cargo.toml" "$WORK_DIR/Cargo.toml.proposed" || true
diff -u "$REPO_DIR/build.rs" "$WORK_DIR/build.rs.proposed" || true
say ""
say "--- variant A: lib.rs includes the committed, per-feature gated tree ---"
diff -u "$REPO_DIR/src/lib.rs" "$WORK_DIR/lib.rs.proposed" || true
say ""
say "NOTE: variant A additionally needs the contract lookup table split per"
say "      schema family (its interface arms reference"
say "      crate::schema::<family>_capnp::...);"
say "      variant C regenerates contract.rs from the shipped schemas instead."

# apply-check: the printed patches must apply to a pristine copy
if command -v patch >/dev/null 2>&1; then
    CHECK_DIR="$WORK_DIR/patch-check"
    rm -rf "$CHECK_DIR"
    mkdir -p "$CHECK_DIR/src"
    cp "$REPO_DIR/Cargo.toml" "$REPO_DIR/build.rs" "$CHECK_DIR/"
    cp "$REPO_DIR/src/lib.rs" "$CHECK_DIR/src/"
    (
        cd "$CHECK_DIR" || exit 1
        diff -u Cargo.toml "$WORK_DIR/Cargo.toml.proposed" > change.patch || true
        diff -u build.rs "$WORK_DIR/build.rs.proposed" >> change.patch || true
        if patch --dry-run -p0 < change.patch >/dev/null 2>&1; then
            say "patch self-check: the printed Cargo.toml/build.rs patch applies cleanly"
        else
            say "patch self-check FAILED: the printed patch does not apply cleanly"
        fi
    )
fi

rule
say "done. artifacts in $OUT_DIR (NOT committed)"
say "  bindings/<stem>_capnp.rs   pre-generated capnp bindings"
say "  schema_modules.rs          per-feature gated module tree"
say "  contract/contract-*.rs     per-batch contract tables (reference)"
say "  manifest.tsv               per-family inventory (bytes, lines, gate)"
rule
