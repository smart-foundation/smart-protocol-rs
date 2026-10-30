#!/bin/sh
#
# regen-bindings.sh — the release script of smart-protocol.
#
# The PUBLISHED crate never runs the capnp compiler. build.rs feeds the
# COMMITTED capnp code-generator requests (codegen/<family>_capnp.bin) to
# capnpc::codegen::CodeGenerationCommand (public API of the capnpc crate) and
# parses the VENDORED canonical schemas (schema/<family>.capnp). This script
# maintains those two committed artifacts and proves the two build paths agree.
#
#   NO ARGUMENTS  -> VERIFY ONLY. Compares every vendored schema against the
#                    canonical tree and every committed request against a
#                    fresh `capnp compile -o-` of that schema. Writes NOTHING.
#   FAMILY...    -> REGENERATE exactly those families (vendored schema copy +
#                    committed request), then PROVE that the default build path
#                    (committed request) and the `codegen` build path (system
#                    capnp binary) emit byte-identical Rust for them.
#
# There is deliberately NO blanket mode: the capnp output for an unchanged
# schema is byte-identical every time, so the committed artifacts stay valid
# until a schema actually changes. Regenerating all 89 families is waste, and
# compiling all 89 families at once is expensive — this script compiles ONE
# family per build.
#
# Usage
#   scripts/regen-bindings.sh                        # verify the whole tree
#   scripts/regen-bindings.sh network                # regenerate + prove 1 family
#   scripts/regen-bindings.sh network types abi      # ... several, one build each
#   scripts/regen-bindings.sh --check-paths network  # prove the paths, write nothing
#
# Environment
#   SMART_SCHEMA_DIR  canonical schema tree (default: ../smart-protocol-official/schema)
#   CAPNP             the capnp binary (default: capnp)
#   CARGO_TARGET_DIR  cargo target dir (default: the crate's target/)
#
# Network: never. Every cargo invocation runs with --offline.
#
# Parallelism: every cargo build here runs with -j6 — the box's standard build
# parallelism. The guard is WHAT gets compiled, never how many jobs run: one
# family per build, never all 89 in one build.

set -eu

REPO_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
SCHEMA_DIR=${SMART_SCHEMA_DIR:-"$REPO_DIR/../smart-protocol-official/schema"}
CAPNP=${CAPNP:-capnp}
VENDOR_DIR="$REPO_DIR/schema"
REQUEST_DIR="$REPO_DIR/codegen"
WORK_DIR="$REPO_DIR/target/regen-bindings"

MODE=verify
FAMILIES=""

say() { printf '%s\n' "$*"; }
rule() { say "------------------------------------------------------------"; }

# Every failure names its cause, so a red run says what to fix.
die() {
    printf 'FATAL [%s] %s\n' "$1" "$2" >&2
    exit 1
}

usage() {
    sed -n '3,35p' "$0" | sed 's/^# \{0,1\}//'
}

for arg in "$@"; do
    case "$arg" in
        --check-paths|--verify-only) MODE=check-paths ;;
        -h|--help) usage; exit 0 ;;
        -*) die "UNKNOWN_OPTION" "$arg (see scripts/regen-bindings.sh --help)" ;;
        *) FAMILIES="$FAMILIES $arg" ;;
    esac
done

rule
say "regen-bindings.sh — mode: $MODE"
rule
say "repo          : $REPO_DIR"
say "canonical tree: $SCHEMA_DIR"
say "capnp binary  : $CAPNP"

# ── preflight ───────────────────────────────────────────────────────────────
if [ ! -d "$SCHEMA_DIR" ]; then
    die "SCHEMA_TREE_MISSING" "canonical schema tree not found: $SCHEMA_DIR (set \$SMART_SCHEMA_DIR)"
fi
if ! command -v "$CAPNP" >/dev/null 2>&1; then
    die "CAPNP_BINARY_MISSING" "the system \`capnp\` compiler is not on PATH (set \$CAPNP to its path)"
fi
if [ ! -d "$VENDOR_DIR" ] || [ ! -d "$REQUEST_DIR" ]; then
    die "PACKAGE_LAYOUT_BROKEN" "expected $VENDOR_DIR and $REQUEST_DIR to exist"
fi
CAPNP_VERSION=$("$CAPNP" --version 2>&1)
say "capnp version : $CAPNP_VERSION"

mkdir -p "$WORK_DIR"

# The committed request of one family: <family>_capnp.bin (the capnp module
# name is the family stem with dashes turned into underscores).
request_path() {
    printf '%s/%s_capnp.bin' "$REQUEST_DIR" "$(printf '%s' "$1" | tr '-' '_')"
}

# The Cargo feature of one family: schema-<family with underscores as dashes>.
feature_name() {
    printf 'schema-%s' "$(printf '%s' "$1" | tr '_' '-')"
}

# The serialized CodeGeneratorRequest of one family, exactly as the capnp
# compiler writes it for a plugin.
compile_request() {
    _family=$1
    _out=$2
    "$CAPNP" compile -o- \
        --src-prefix="$SCHEMA_DIR" \
        --import-path="$SCHEMA_DIR" \
        "$SCHEMA_DIR/$_family.capnp" > "$_out"
}

# ── verify: are the committed artifacts current? ────────────────────────────
verify_tree() {
    checked=0
    stale=0
    for canonical in "$SCHEMA_DIR"/*.capnp; do
        family=$(basename "$canonical" .capnp)
        vendored="$VENDOR_DIR/$family.capnp"
        request=$(request_path "$family")
        checked=$((checked + 1))

        if [ ! -f "$vendored" ]; then
            say "  STALE [VENDORED_SCHEMA_MISSING] $family — run: scripts/regen-bindings.sh $family"
            stale=$((stale + 1))
            continue
        fi
        if ! cmp -s "$canonical" "$vendored"; then
            say "  STALE [VENDORED_SCHEMA_DIFFERS] $family — run: scripts/regen-bindings.sh $family"
            stale=$((stale + 1))
            continue
        fi
        if [ ! -f "$request" ]; then
            say "  STALE [REQUEST_MISSING] $family — run: scripts/regen-bindings.sh $family"
            stale=$((stale + 1))
            continue
        fi
        compile_request "$family" "$WORK_DIR/check-$family.bin"
        if ! cmp -s "$WORK_DIR/check-$family.bin" "$request"; then
            say "  STALE [REQUEST_STALE] $family — the committed request is not what the capnp compiler writes now"
            stale=$((stale + 1))
        fi
        rm -f "$WORK_DIR/check-$family.bin"
    done

    for vendored in "$VENDOR_DIR"/*.capnp; do
        family=$(basename "$vendored" .capnp)
        if [ ! -f "$SCHEMA_DIR/$family.capnp" ]; then
            say "  STALE [ORPHAN_VENDORED_SCHEMA] $family — not in the canonical tree"
            stale=$((stale + 1))
        fi
    done
    for request in "$REQUEST_DIR"/*.bin; do
        base=$(basename "$request" .bin)
        family=$(printf '%s' "$base" | sed 's/_capnp$//')
        if [ ! -f "$SCHEMA_DIR/$family.capnp" ]; then
            say "  STALE [ORPHAN_REQUEST] $base — not in the canonical tree"
            stale=$((stale + 1))
        fi
    done

    rule
    say "verified $checked families against $SCHEMA_DIR"
    if [ "$stale" -gt 0 ]; then
        die "STALE_ARTIFACTS" "$stale committed artifact(s) are out of date — regenerate the families named above"
    fi
    say "all committed artifacts are current — nothing to regenerate"
    rule
}

# ── the two build paths ─────────────────────────────────────────────────────
# Build one family twice and byte-compare the generated Rust:
#   default path : the committed CodeGeneratorRequest (no capnp binary)
#   codegen path : the system capnp binary compiling the canonical schema
# Each build compiles exactly ONE family plus the foundation schemas.
build_paths() {
    _family=$1
    _feature=$(feature_name "$_family")

    if ! grep -q "^$_feature[[:space:]]*=" "$REPO_DIR/Cargo.toml"; then
        die "NO_FEATURE_FOR_FAMILY" "$_family has no '$_feature' feature in Cargo.toml — the two-path comparison cannot run for it"
    fi

    cd "$REPO_DIR"

    # default path: from the committed request
    touch build.rs
    if ! cargo build --offline -j6 --no-default-features --features "std,$_feature" \
        --message-format=json > "$WORK_DIR/build-default.json" 2> "$WORK_DIR/build-default.log"; then
        die "DEFAULT_PATH_BUILD_FAILED" "cargo build (default path) failed for $_family — see $WORK_DIR/build-default.log"
    fi
    default_out=$(sed -n 's/.*"reason":"build-script-executed".*"out_dir":"\([^"]*\)".*/\1/p' "$WORK_DIR/build-default.json" | tail -1)
    if [ -z "$default_out" ]; then
        die "DEFAULT_PATH_NO_OUT_DIR" "cargo build produced no build-script output for $_family (see $WORK_DIR/build-default.log)"
    fi
    if ! grep -q "generated .* schema module(s) from the committed capnp CodeGeneratorRequest(s)" "$WORK_DIR/build-default.log"; then
        die "DEFAULT_PATH_NOT_TAKEN" "the default build did not report the committed-request path (see $WORK_DIR/build-default.log)"
    fi

    # codegen path: the system capnp binary, against the canonical tree
    touch build.rs
    if ! SMART_SCHEMA_DIR="$SCHEMA_DIR" cargo build --offline -j6 --no-default-features \
        --features "std,$_feature,codegen" \
        --message-format=json > "$WORK_DIR/build-codegen.json" 2> "$WORK_DIR/build-codegen.log"; then
        die "CODEGEN_PATH_BUILD_FAILED" "cargo build (codegen path) failed for $_family — see $WORK_DIR/build-codegen.log"
    fi
    codegen_out=$(sed -n 's/.*"reason":"build-script-executed".*"out_dir":"\([^"]*\)".*/\1/p' "$WORK_DIR/build-codegen.json" | tail -1)
    if [ -z "$codegen_out" ]; then
        die "CODEGEN_PATH_NO_OUT_DIR" "cargo build produced no build-script output for $_family (see $WORK_DIR/build-codegen.log)"
    fi
    if ! grep -q "compiled .* schema file(s)" "$WORK_DIR/build-codegen.log"; then
        die "CODEGEN_PATH_NOT_TAKEN" "the codegen build did not report the capnp-binary path (see $WORK_DIR/build-codegen.log)"
    fi

    # byte comparison of everything the build script generated
    compared=0
    for generated in "$default_out"/*.rs; do
        name=$(basename "$generated")
        if [ ! -f "$codegen_out/$name" ]; then
            die "PATHS_DISAGREE" "$name is missing from the codegen path output"
        fi
        if ! cmp -s "$generated" "$codegen_out/$name"; then
            say "  default : $default_out/$name"
            say "  codegen : $codegen_out/$name"
            die "PATHS_DISAGREE" "$name differs between the default path and the codegen path"
        fi
        compared=$((compared + 1))
    done
    for generated in "$codegen_out"/*.rs; do
        name=$(basename "$generated")
        if [ ! -f "$default_out/$name" ]; then
            die "PATHS_DISAGREE" "$name is missing from the default path output"
        fi
    done

    say "  family $_family: $compared generated file(s) byte-identical on both paths"
    say "    default path: $default_out"
    say "    codegen path: $codegen_out"
}

# ── regenerate one family ───────────────────────────────────────────────────
regenerate_family() {
    _family=$1
    canonical="$SCHEMA_DIR/$_family.capnp"
    vendored="$VENDOR_DIR/$_family.capnp"
    request=$(request_path "$_family")

    if [ ! -f "$canonical" ]; then
        die "FAMILY_NOT_IN_CANONICAL_TREE" "$_family.capnp is not in $SCHEMA_DIR"
    fi

    cp "$canonical" "$vendored"
    compile_request "$_family" "$WORK_DIR/$_family.bin"
    cp "$WORK_DIR/$_family.bin" "$request"
    rm -f "$WORK_DIR/$_family.bin"

    if ! cmp -s "$canonical" "$vendored"; then
        die "VENDORED_SCHEMA_DIFFERS" "$_family — the vendored copy does not match the canonical schema"
    fi
    compile_request "$_family" "$WORK_DIR/$_family.check.bin"
    if ! cmp -s "$WORK_DIR/$_family.check.bin" "$request"; then
        rm -f "$WORK_DIR/$_family.check.bin"
        die "REQUEST_REGENERATION_FAILED" "$_family — the committed request is not reproducible"
    fi
    rm -f "$WORK_DIR/$_family.check.bin"
    say "  regenerated $vendored"
    say "  regenerated $request"
}

# ── main ────────────────────────────────────────────────────────────────────
if [ -z "$(printf '%s' "$FAMILIES" | tr -d ' ')" ]; then
    verify_tree
    exit 0
fi

rule
say "families: $FAMILIES"
for family in $FAMILIES; do
    rule
    say "family: $family"
    if [ "$MODE" = "verify" ]; then
        regenerate_family "$family"
    fi
    build_paths "$family"
done
rule
say "done: $(printf '%s' "$FAMILIES" | wc -w | tr -d ' ') family(ies) processed; the committed artifacts are current and both build paths agree"
rule
