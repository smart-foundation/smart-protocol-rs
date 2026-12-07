# Publishing smart-protocol (and, after it, smart-cli)

The publish runbook for the contract crate and the client crate that depends on
it. Every claim below was measured on this machine on **2026-10-30**; the
commands are given so every claim can be re-checked.

**Status (2026-10-30): `smart-protocol` is publishable and verified as such, but
is NOT on crates.io yet.** The crate is `publish = true`; its build needs **no
`capnp` binary and no schema tree outside the package**; `cargo publish
--dry-run` exits 0. The only thing missing for a real publish is a crates.io
credential (and the irreversible act of claiming the name).

The `smart-protocol` package contains everything its build needs:

| Artifact | Count | Why |
| --- | --- | --- |
| `schema/*.capnp` | 89 | the canonical schemas — `build.rs` parses them for ids, fields, interfaces and method ids |
| `codegen/*_capnp.bin` | 89 | the capnp compiler's own intermediate representation (a serialized `CodeGeneratorRequest`) — `build.rs` feeds these to `capnpc::codegen::CodeGenerationCommand`, so no `capnp` binary is needed |
| `build.rs`, `src/lib.rs` | 2 | the build script and the crate root |
| `Cargo.toml`, `Cargo.lock`, `Cargo.toml.orig` | 3 | cargo always includes these |
| `README.md`, `LICENSE-MIT`, `LICENSE-APACHE` | 3 | the readme and the license pair (`license = "MIT OR Apache-2.0"`) |

187 files, 10.3 MiB raw, **2.5 MiB compressed** (the crates.io limit applies to
the compressed `.crate`: 10 MiB).

---

## 1. crates.io name status

Measured **2026-10-30T10:51:08Z – 2026-10-30T10:51:10Z**:

| Name | HTTP status | Reading |
| --- | --- | --- |
| `smart-protocol` | **404** | free — the API answers ``crate `smart-protocol` does not exist`` |
| `smart-cli` | **404** | free — ``crate `smart-cli` does not exist`` |
| `smart-lib` | **404** | free — ``crate `smart-lib` does not exist`` |

```sh
for n in smart-protocol smart-cli smart-lib; do
  printf '%s -> ' "$n"
  curl -s -H 'User-Agent: smart-protocol-release-check/1.0' \
       -o "/tmp/crates-$n.json" -w '%{http_code}\n' \
       "https://crates.io/api/v1/crates/$n"
done
```

**The `User-Agent` header matters.** Without it crates.io answers **HTTP 403 to
every request** — including a control probe of a crate that certainly exists
(`serde` → 403) — which proves nothing about the names. With the header, the
three names answer **404**, i.e. they were free at the timestamp above.

Reading the API: **404 = the name is free**; **200 = taken**; 403 without a
`User-Agent`, 5xx or a timeout = *unverified*, never "free".

**Re-verify all three immediately before the first publish.** Names are allocated
first-come-first-serve and are irreversible once claimed; a name that was free
last week may be gone today.

---

## 2. The publish order (forced, not preferred)

```
smart-protocol   (the contract crate)   →   smart-cli   (the client)
```

1. **`smart-protocol` first.** It is the only crate every artifact may depend
   on. Until it exists on crates.io the client cannot be published: its
   dependency cannot resolve from the registry.
2. **`smart-cli` second.** `smart-cli-ng/Cargo.toml` carries
   `smart-protocol = { path = "../smart-protocol-rs", version = "0.1.0", default-features = false }`.
   Cargo strips the `path` from the *published* manifest and resolves the
   `version` against the registry, so `smart-protocol 0.1.0` must already be on
   crates.io. Step 6 below makes the dependency explicit instead of implicit.

**Names must be claimed before anything is published.** The first publish of
`smart-protocol` claims that name permanently. If a name turns out to be taken
by someone else, the artifact has to be renamed everywhere (crate name, binary
name, install docs) — do that before the first publish, never after.

---

## 3. The runbook, in order

### Step 0 — credentials and the name check

```sh
cargo login                 # a crates.io API token from https://crates.io/me
# then re-run the three curl probes of section 1 and record the codes
```

### Step 1 — regenerate (only what changed) and verify the committed artifacts

```sh
cd /home/lufuno/smart/smart-protocol-rs

# 1a. stale-artifact check: compares every vendored schema against the
#     canonical tree and every committed CodeGeneratorRequest against a fresh
#     `capnp compile -o-`. Writes NOTHING. This is the default mode.
sh scripts/regen-bindings.sh

# 1b. regenerate ONE family (after a schema actually changed) and prove that
#     the default build path and the `codegen` build path emit byte-identical
#     Rust for it. One family per build — never all 89.
sh scripts/regen-bindings.sh network
sh scripts/regen-bindings.sh --check-paths types      # prove, write nothing
```

There is deliberately **no blanket mode**: the capnp output for an unchanged
schema is byte-identical every time, so the committed artifacts stay valid until
a schema changes. `scripts/regen-bindings.sh` fails loudly with a named cause
(`STALE_ARTIFACTS`, `FAMILY_NOT_IN_CANONICAL_TREE`, `NO_FEATURE_FOR_FAMILY`,
`PATHS_DISAGREE`, `DEFAULT_PATH_NOT_TAKEN`, `CODEGEN_PATH_NOT_TAKEN`, …).

### Step 2 — build it the way a consumer will

```sh
cargo build --offline -j6                              # default features: schema-network + std
cargo build --offline -j6 --features codegen           # development path, one family
```

### Step 3 — package, and look at what would be uploaded

```sh
cargo package --list --allow-dirty     # cheap: no build
cargo package --allow-dirty -j6        # produces target/package/smart-protocol-0.1.0.crate
ls -l target/package/smart-protocol-0.1.0.crate         # must stay under 10485760 bytes
tar -tzf target/package/smart-protocol-0.1.0.crate | sort
```

The file list must contain `schema/*.capnp` (89), `codegen/*_capnp.bin` (89),
`build.rs`, `src/lib.rs`, `README.md`, `LICENSE-MIT`, `LICENSE-APACHE` — and
**must not** contain `scripts/` or `docs/` (development-only, excluded by the
`include` list in `Cargo.toml`).

### Step 4 — the packaged-crate proof (capnp absent, no schema tree, no network)

This is the evidence that a crates.io build sandbox can build the crate. It is
one build of the default feature set, in a temp directory outside the
repository:

```sh
# extract the .crate to a temp dir OUTSIDE the workspace
rm -rf /tmp/pubcheck && mkdir -p /tmp/pubcheck
tar -xzf target/package/smart-protocol-0.1.0.crate -C /tmp/pubcheck

# a PATH that provably lacks capnp: every /usr/bin entry except capnp*
mkdir -p /tmp/pubcheck/minbin
for f in /usr/bin/*; do b=$(basename "$f"); case "$b" in capnp*) continue;; esac
  ln -sf "$f" "/tmp/pubcheck/minbin/$b"; done

# and mask the capnp binaries themselves, so even an absolute path finds a
# non-executable stub instead of the compiler
mkdir -p /tmp/pubcheck/stubs
for b in capnp capnpc capnpc-c++ capnpc-capnp; do : > "/tmp/pubcheck/stubs/$b"; chmod 644 "/tmp/pubcheck/stubs/$b"; done

# the build itself, in a sandbox: no capnp on PATH, /home/lufuno/smart masked
# (so neither ../smart-protocol-official/schema nor the absolute fallback
# exists), and the network namespace unshared
bwrap --ro-bind /usr /usr --ro-bind /lib /lib --ro-bind /lib64 /lib64 \
      --symlink usr/bin /bin --symlink usr/bin /sbin --ro-bind /etc /etc \
      --ro-bind /tmp/pubcheck/stubs/capnp /usr/bin/capnp \
      --bind /home/lufuno /home/lufuno --tmpfs /home/lufuno/smart \
      --bind /tmp/pubcheck /tmp/pubcheck --proc /proc --dev /dev --unshare-net \
      --setenv PATH /tmp/pubcheck/minbin --setenv HOME /home/lufuno \
      --setenv CARGO_HOME /home/lufuno/.cargo --setenv RUSTUP_HOME /home/lufuno/.rustup \
      --chdir /tmp/pubcheck/smart-protocol-0.1.0 \
      /bin/sh -c 'command -v capnp; cargo build --offline -j6 --target-dir /tmp/pubcheck/target'
```

Expected: `command -v capnp` prints nothing, and the build ends with

```
warning: smart-protocol@0.1.0: smart-protocol: generated 5 schema module(s) from the committed capnp CodeGeneratorRequest(s) for [network.capnp]
    Finished `dev` profile [unoptimized + debuginfo] target(s) in ...
```

A build that prints `compiled N schema file(s)` instead used the `capnp`
binary — that is the failure mode this proof exists to catch.

### Step 5 — publish `smart-protocol`

```sh
cd /home/lufuno/smart/smart-protocol-rs
cargo publish --dry-run --allow-dirty -j6  # must exit 0
cargo publish                              # irreversible: claims the name
```

`cargo publish` needs the tree to be clean; commit first (or pass
`--allow-dirty` deliberately). **Publishing freezes the contract surface**: the
published `0.1.0` is the contract's Rust binding of the schemas at that
revision. A schema change afterwards is a new version (`0.1.1`, `0.2.0`), never
a re-upload of `0.1.0` — crates.io does not allow it.

Verify:

```sh
curl -s -H 'User-Agent: smart-protocol-release-check/1.0' \
     -o /dev/null -w '%{http_code}\n' https://crates.io/api/v1/crates/smart-protocol   # 200
cargo install smart-protocol --version 0.1.0 --root /tmp/protocol-install -j6          # must succeed
```

### Step 6 — switch `smart-cli-ng` to a version dependency (after the crate exists)

**Only after `smart-protocol 0.1.0` is on crates.io.** Do not touch it before:
a version-only dependency cannot resolve until then. In
`/home/lufuno/smart/smart-cli-ng/Cargo.toml`, both the `[dependencies]` and the
`[dev-dependencies]` entry:

```toml
# before
smart-protocol = { path = "../smart-protocol-rs", version = "0.1.0", default-features = false }
# after
smart-protocol = { version = "0.1.0", default-features = false }
```

(Without the edit, cargo strips the `path` from the published manifest anyway and
resolves `0.1.0` from the registry — the edit makes the dependency explicit and
survives a move of the local checkout.)

### Step 7 — publish `smart-cli`

```sh
cd /home/lufuno/smart/smart-cli-ng
cargo build --offline -j6
cargo package --allow-dirty -j6
cargo package --list --allow-dirty
cargo publish --dry-run --allow-dirty -j6  # the verification build must resolve
                                          # smart-protocol FROM THE REGISTRY
cargo publish
```

### Step 8 — verify the install path the founder cares about

```sh
cargo install smart-cli --root /tmp/x -j6
/tmp/x/bin/smart --version
```

### Never

* `cargo publish` without `--dry-run` first.
* `cargo publish --workspace`, `--all-features` — one crate at a time.
* Publishing before the name check of section 1.
* `cargo clean` — the target directory is the cache that makes the checks cheap.
* A build other than `-j6` — the box's standard build parallelism. The guard is
  **what** gets compiled (one family per build; never all 89 families in one
  build), never the job count.

---

## 4. Abort / rollback after a failed publish

| Situation | What happened | What to do |
| --- | --- | --- |
| `cargo publish --dry-run` fails | nothing was uploaded; the crate does not exist | fix the cause, re-run the dry run. Nothing to roll back |
| `cargo publish` fails **before** the upload (auth, name taken, size) | nothing was uploaded; the name is still free | fix and re-run. If the name is taken, rename the crate everywhere *before* trying again |
| `cargo publish` fails **during/after** the upload | the upload may or may not have landed | check `curl -s -H 'User-Agent: …' -o /dev/null -w '%{http_code}\n' https://crates.io/api/v1/crates/smart-protocol`. If it answers 200, the version IS published: wait for the index to catch up (minutes to an hour) and **do not** re-publish the same version |
| the published `0.1.0` is broken | the version exists and is immutable | publish a fixed `0.1.1` (`cargo publish` after bumping `version`), and `cargo yank --vers 0.1.0 smart-protocol` to warn users. Yanking does not un-publish: the version and the name stay claimed forever |
| the published `0.1.0` is fine but a client breaks | — | the fix is a new client version; the contract crate's version only changes if the contract changed |

There is no "un-publish". The name and every version number stay claimed.

---

## 5. The evidence (measured 2026-10-30)

### 5.1 The committed artifacts were current — no regeneration was needed

```console
$ diff -r --brief /home/lufuno/smart/smart-protocol-official/schema ./schema
SCHEMA TREES IDENTICAL            # 89 files, identical md5 of the md5 list

$ # every committed request vs a fresh `capnp compile -o-` of the canonical schema
identical=89 stale=0 elapsed=1s
```

So the committed `schema/*.capnp` and `codegen/*_capnp.bin` were already
correct, and `scripts/regen-bindings.sh` (verify mode) reports the same.

### 5.2 The two build paths emit byte-identical Rust

Default path (from the committed `CodeGeneratorRequest`) vs `codegen` path (the
system `capnp` binary compiling the canonical tree), family `network` + the
foundation trio — 7 generated files, all identical:

```console
$ diff -r <default-out-dir> <codegen-out-dir>
BYTE-IDENTICAL: default path == codegen path (7 files)
abi_capnp.rs           fb7edf6d43fb85241ebaeecc4d93e775
capability_capnp.rs    64f83b0da27c64dceecb40205069db54
cli_capnp.rs           aa99068db977a3640be161b0779b818d
contract.rs            eece2b5977b12dc48f79a041b08a4d4d
network_capnp.rs       ee2f4baba1bcb60a216494173b67f4e0
schema_modules.rs      dca86ccf06c20ac568cf849fe3ca9360
types_capnp.rs         1e91a7a530c222dd960328dcba07044d
```

The development path reports `compiled 5 schema file(s) for [network.capnp]`;
the default path reports `generated 5 schema module(s) from the committed capnp
CodeGeneratorRequest(s) for [network.capnp]`.

The system compiler used for the development path: **Cap'n Proto version 1.4.0**
(`/usr/bin/capnp`, installed).

### 5.3 The packaged crate builds with no capnp, no schema tree, no network

See step 4 for the exact recipe. Inside the sandbox:

```console
PATH=/tmp/pubcheck/minbin
command -v capnp -> (not found)
command -v capnpc -> (not found)
/usr/bin/capnp executable? -> NO (masked to an empty non-executable stub)
/home/lufuno/smart entries -> 0
sibling ../smart-protocol-official/schema -> not reachable
crates.io DNS -> unreachable (network namespace unshared)

   Compiling smart-protocol v0.1.0 (/tmp/pubcheck/smart-protocol-0.1.0)
warning: smart-protocol@0.1.0: smart-protocol: generated 5 schema module(s) from the committed capnp CodeGeneratorRequest(s) for [network.capnp]
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 9.30s
build exit=0
```

### 5.4 `cargo publish --dry-run`

```console
$ cargo publish --dry-run --allow-dirty -j6; echo "EXIT_CODE=$?"
    Updating crates.io index
   Packaging smart-protocol v0.1.0 (/home/lufuno/smart/smart-protocol-rs)
    Updating crates.io index
    Packaged 187 files, 10.3MiB (2.5MiB compressed)
   Verifying smart-protocol v0.1.0 (/home/lufuno/smart/smart-protocol-rs)
   Compiling smart-protocol v0.1.0 (/home/lufuno/smart/smart-protocol-rs/target/package/smart-protocol-0.1.0)
warning: smart-protocol@0.1.0: smart-protocol: generated 5 schema module(s) from the committed capnp CodeGeneratorRequest(s) for [network.capnp]
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 7.00s
   Uploading smart-protocol v0.1.0 (/home/lufuno/smart/smart-protocol-rs)
warning: aborting upload due to dry run
EXIT_CODE=0
```

### 5.5 `cargo package --list --allow-dirty`

187 entries: the 9 cargo/readme/license/manifest files listed in the table at
the top, plus 89 `schema/*.capnp` and 89 `codegen/*_capnp.bin`. No
`scripts/`, no `docs/`, no `target/`.

---

## 6. Known gaps (not fixed by the publish work)

| Finding | Where | Action |
| --- | --- | --- |
| `schema-search` is a **dangling feature**: there is no `search.capnp` in the contract tree, so `cargo build --features schema-search` panics in `build.rs` ("schema file(s) not found"). | `Cargo.toml` (`schema-search`) | Either add `search.capnp` to the contract or drop the feature. A feature without a family is a lie. |
| 5 schemas have **no feature of their own** and are imported by nobody: `app`, `display`, `framebuffer`, `service`, `windowmanager`. They are unreachable from any feature today, so `scripts/regen-bindings.sh` cannot run the two-path comparison for them (`NO_FEATURE_FOR_FAMILY`). | contract tree vs `Cargo.toml` | Give them features (`schema-app`, …) or record them as deliberately excluded. |
| The contract repository has **no LICENSE files** although its README declares "MIT OR Apache-2.0". | `smart-protocol-official/` | Copy the same `LICENSE-MIT` + `LICENSE-APACHE` pair this crate carries. (Out of scope here: that repository is read-only for this work.) |
| `documentation = "https://docs.rs/smart-protocol"` is not live yet (HTTP 404 as of 2026-10-29); it becomes live at the first publish. | `Cargo.toml` | Nothing to do — it is the registry's own docs host for this crate name. |
| `smart-cli-ng` still carries a `path` dependency on this crate. | `smart-cli-ng/Cargo.toml` | Switch it in step 6, after the crate is on crates.io. Not done by this work, by design. |
