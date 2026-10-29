# Publishing smart-protocol (and, after it, smart-cli and smart-lib)

The publish runbook for the contract crate and the two crates that depend on it.
Everything below was measured on this machine on **2026-10-28 / 2026-10-29**;
the commands are given so every claim can be re-checked.

**Status: the contract crate is NOT published yet, on purpose.** `publish = false`
stays in `Cargo.toml` until the crate can be built by a user who has nothing but
a Rust toolchain. The blocker, the evidence and the fix are below. A crate that
cannot be built for its users is worse than an unpublished one — and it would
also break `cargo install smart-cli` for every user.

---

## 1. crates.io name status

| Name | Status (this pass — no network call was made) | How to verify |
| --- | --- | --- |
| `smart-protocol` | **unverified — network unavailable** | `curl -sS -o /dev/null -w '%{http_code}\n' https://crates.io/api/v1/crates/smart-protocol` |
| `smart-cli` | **unverified — network unavailable** | `curl -sS -o /dev/null -w '%{http_code}\n' https://crates.io/api/v1/crates/smart-cli` |
| `smart-lib` | **unverified — network unavailable** | `curl -sS -o /dev/null -w '%{http_code}\n' https://crates.io/api/v1/crates/smart-lib` |

Reading the API: **HTTP 404 = the name is free** (the API answers
`{"errors":[{"detail":"crate \`smart-protocol\` does not exist"}]}`); **HTTP 200 = the
name is taken**; any other status (403 without a `User-Agent`, 5xx, timeout) proves
nothing and must be recorded as *unverified*, never as "free".

**Re-verify all three immediately before the first publish.** Names are allocated
first-come-first-serve and are irreversible once claimed; a name that was free last
week may be gone today.

### Evidence captured earlier in this session (separate probes, not re-checked in this pass)

These were real API responses, taken with a `User-Agent` header, together with a
control probe that proves the endpoint was answering normally:

| Probe | Result |
| --- | --- |
| `GET /api/v1/crates/smart-protocol` (2026-10-28T21:57:43Z) | **HTTP 404** — body: ``crate `smart-protocol` does not exist`` |
| `GET /api/v1/crates/smart-cli` (2026-10-28T21:57:43Z) | **HTTP 404** — body: ``crate `smart-cli` does not exist`` |
| `GET /api/v1/crates/smart-lib` (2026-10-28T21:57:43Z) | **HTTP 404** — body: ``crate `smart-lib` does not exist`` |
| `GET /api/v1/crates/smart-protocol` (2026-10-29T10:21:44Z) | **HTTP 404** |
| `GET /api/v1/crates/smart-cli` (2026-10-29T10:21:44Z) | **HTTP 404** |
| `GET /api/v1/crates/smart-lib` (2026-10-29T10:21:44Z) | **HTTP 404** |
| **control:** `GET /api/v1/crates/serde` | **HTTP 200** (the API was answering) |

Read that as: the three names were free at those timestamps. The table above stays
`unverified` because this pass made no network call — re-run the three commands
before publishing and record the new statuses here.

---

## 2. The publish order (forced, not preferred)

```
smart-protocol   (the contract crate)   →   smart-cli   (the client)   →   smart-lib   (the host)
```

The order is forced by the dependency graph:

1. **`smart-protocol` first.** It is the only crate every artifact may depend on
   (law L1, contract-only coupling). Until it exists on crates.io, neither of the
   other two can be published: their version dependency cannot resolve.
2. **`smart-cli` second.** `smart-cli-ng/Cargo.toml` currently carries a path
   dependency (`smart-protocol = { path = "../smart-protocol-rs" }`). At publish
   time cargo resolves a path+version dependency **by version against the
   registry**, not against the path — so the path dep must first be replaced by a
   plain version dep (`smart-protocol = { version = "0.1", default-features = false,
   features = [...] }`), and `smart-protocol 0.1.x` must already be on crates.io.
   Publishing the client first fails with "no matching package named `smart-protocol`
   found".
3. **`smart-lib` last.** Same rule: the host crate depends on the contract crate
   (and, per L1, on no implementation crate). It can only be published once the
   contract crate is on crates.io; the client is not a dependency of the host, so
   `smart-cli` and `smart-lib` are independent of each other — but publishing the
   host before the contract is impossible.

**Names must be claimed before anything is published.** The first publish of
`smart-protocol` claims that name permanently; `smart-cli` and `smart-lib` are
claimed by their own first publishes. If a name turns out to be taken by someone
else, the artifact has to be renamed everywhere (crate name, binary name, install
docs) — do that before the first publish, never after.

---

## 3. The capnp-binary blocker (why `publish = false`)

### What the packaged crate needs at build time

`build.rs` compiles the canonical schemas into Rust **at build time**:

* it runs the **system `capnp` binary** (1.4.0 here) through the `capnpc` crate
  (0.27.0) — `build.rs:165` `compile()` calls `capnpc::CompilerCommand`, which
  spawns `capnp compile`;
* it reads the **canonical schema tree** from `$SMART_SCHEMA_DIR`, or
  `<manifest>/../smart-protocol-official/schema`, or the absolute path
  `/home/lufuno/smart/smart-protocol-official/schema` — `build.rs:79`.

Neither of those exists in a crates.io build sandbox: there is no `capnp`
compiler installed (and no way to install one), and no schema tree outside the
crate.

### What the package actually contains

```console
$ cargo package --list --allow-dirty
.cargo_vcs_info.json
.gitignore
Cargo.lock
Cargo.toml
Cargo.toml.orig
LICENSE-APACHE
LICENSE-MIT
README.md
build.rs
docs/PUBLISHING.md
scripts/regen-bindings.sh
src/lib.rs
```

**No `.capnp` schemas. No pre-generated bindings.** The contract's schema tree
lives in a sibling repository and is therefore not part of the package.

### Evidence

**(a) `cargo publish --dry-run` refuses to publish** (the `publish = false` gate
is doing its job):

```console
$ cargo publish --dry-run
error: `smart-protocol` cannot be published.
`package.publish` must be set to `true` or a non-empty list in Cargo.toml to publish.
```

**(b) A local `cargo package` verifies green — but only because this machine has
both prerequisites** (`capnp` 1.4.0 installed, schema tree present at the
hard-coded absolute path):

```console
$ cargo package --allow-dirty -j6
   Packaging smart-protocol v0.1.0 (/home/lufuno/smart/smart-protocol-rs)
   Packaged 12 files, 99.3KiB (29.8KiB compressed)
   Verifying smart-protocol v0.1.0 (.../target/package/smart-protocol-0.1.0)
   Compiling smart-protocol v0.1.0 (...)
warning: smart-protocol@0.1.0: smart-protocol: compiled 5 schema file(s) for [network.capnp]
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 8.05s
```

That green build is a **false positive**: it is this machine's environment, not
the package's. The sandbox reproduction below removes both prerequisites.

**(c) The packaged crate, built in a sandbox that mimics crates.io (no `capnp` on
`PATH`, no schema tree), fails.** The reproduction extracts the `.crate` tarball
into a fresh directory and builds it under `bwrap` with a `PATH` that contains
every `/usr/bin` tool *except* `capnp`/`capnpc`, with `/home/lufuno/smart` masked
by an empty tmpfs and without network access:

```console
$ bwrap --ro-bind /usr /usr ... --tmpfs /home/lufuno/smart \
      --setenv PATH /tmp/fakebin:/home/lufuno/.cargo/bin ... \
      cargo build --offline -j6

error: failed to run custom build command for `smart-protocol v0.1.0`
  --- stderr
  thread 'main' panicked at build.rs:94:5:
  build.rs: cannot find the schema tree (tried: $SMART_SCHEMA_DIR,
      <manifest>/../smart-protocol-official/schema,
      /home/lufuno/smart/smart-protocol-official/schema).
```

**(d) With the schema tree mounted back in, but still no `capnp` compiler, it
fails one step later — on the binary itself:**

```console
  thread 'main' panicked at build.rs:665:29:
  build.rs: failed to run `capnp --version`: No such file or directory (os error 2)
```

**(e) Control — same sandbox, with `capnp` on `PATH` — builds green.** So the
failure is caused by exactly the two missing prerequisites, not by the package.

**Conclusion:** publishing the crate as it stands would put a crate on crates.io
that **every user fails to build**. `cargo install smart-cli` would fail for the
same reason, one step later, because `smart-cli` depends on `smart-protocol`.

---

## 4. The two candidate fixes

### (a) Ship pre-generated bindings — **recommended**

The bindings for all 89 schema families are generated once, committed to this
repository, and the published build **never invokes `capnp`**. A release script
regenerates them; the generated tree is reviewable and reproducible.

* **Cost — repository size (measured, `scripts/regen-bindings.sh`, 2026-10-29):**

  | Artifact | Bytes | Lines |
  | --- | --- | --- |
  | `bindings/` — 89 generated families | 119,138,453 | 2,227,995 |
  | `schema_modules.rs` — per-feature module tree | 10,955 | 181 |
  | **pre-generated tree, total** | **119,149,408** | **2,228,176** |
  | the same tree gzip-compressed (what a `.crate` looks like) | 4,943,719 (4.71 MiB) | — |
  | canonical schema tree (`schema/*.capnp`, for reference) | 1,919,807 | 50,257 |

  The raw tree is 113.6 MiB, but the **crates.io limit applies to the uploaded
  `.crate` file (10 MiB)** and the compressed tree is 4.71 MiB — it fits, with
  room for the schemas (~0.4 MiB compressed) and the rest of the crate. The cost
  that remains is repository weight: ~114 MiB of generated Rust in git history,
  and a large clone for contributors.

* **Cost — churn:** every schema change regenerates the affected families. The
  diff is large but mechanical, and the release script prints the exact inventory
  (`manifest.tsv`: per family, its feature, its gate, its size). A schema change
  that does not change the shape produces no diff at all (the capnp codegen is
  deterministic).

### (b) Keep build-time codegen and require users to install `capnp`

`build.rs` stays as it is; the published crate documents "install Cap'n Proto
1.4.0 first".

**This is not acceptable.** It makes `cargo install smart-cli` fail for ordinary
users — most of whom will not have a C++ toolchain installed, and cannot install
one inside the crates.io build sandbox either. A client that only installs with a
compiler toolchain pre-installed is not an installable client; the whole point of
Phase 3 is `cargo install smart-cli` on a clean machine. It also makes the
contract crate unusable in CI images, container builds and any locked-down
environment.

### (c) A cheaper variant of (a) — measured, recommended as the refinement of (a)

Instead of committing the 114 MiB of generated Rust, commit the **capnp compiler's
intermediate representation** and let `capnpc` generate the Rust at build time
without the `capnp` binary:

* `capnp compile -o- --src-prefix=<schema> <family>.capnp > <family>.bin` writes a
  serialized `CodeGeneratorRequest` — the parsed schema, ready for a plugin.
* `capnpc::codegen::CodeGenerationCommand` is **public API** in the `capnpc` crate
  (0.27.0, already a build-dependency here) and takes that request from any
  `Read`; it generates exactly the same Rust the current build produces, because it
  is the same crate and the same version.
* Measured size of the 89 per-family requests: **8,811,144 bytes** raw,
  **2,126,873 bytes (2.0 MiB)** compressed — an order of magnitude smaller than
  the generated Rust, and the generated code stays out of git.

This is the follow-up to evaluate first; it keeps the published build free of any
external binary while keeping the repository small. If it is not adopted, (a) is
still correct and publishable.

---

## 5. The exact commands, in order

### Step 0 — claim and verify the names (before anything is published)

```sh
for n in smart-protocol smart-cli smart-lib; do
  printf '%s -> ' "$n"
  curl -sS -H 'User-Agent: smart-protocol-release-check/1.0' \
       -o "/tmp/crates-$n.json" -w '%{http_code}\n' \
       "https://crates.io/api/v1/crates/$n"
done
# 404 = free, 200 = taken. Anything else = unverified; retry, never assume.
```

Then register the owner account: `cargo login` (a crates.io API token from
<https://crates.io/me>), and `cargo owner --add <github-handle> smart-protocol`
once the crate exists.

### Step 1 — the contract crate (`smart-protocol`, this repository)

```sh
cd /home/lufuno/smart/smart-protocol-rs

# 0. the tree must be clean and the build green
cargo build -j6 --features schema-discovery

# 1. regenerate the bindings (only after the follow-up restructure; until then
#    this only produces artifacts under target/)
sh scripts/regen-bindings.sh

# 2. package and inspect what WOULD be uploaded
cargo package --allow-dirty -j6
cargo package --list --allow-dirty
tar -tzf target/package/smart-protocol-0.1.0.crate | sort

# 3. the gate: publish = true only now
cargo publish --dry-run
```

**What to check in `cargo publish --dry-run`:**

* `Packaged N files, … (… compressed)` — the compressed size must stay under the
  crates.io limit of 10,485,760 bytes; check it with
  `ls -l target/package/smart-protocol-0.1.0.crate`.
* `Verifying …` followed by `Compiling smart-protocol …` — **the verification build
  must not print `compiled N schema file(s)`**: that line means the build invoked
  `capnp`, i.e. the crate still needs the external compiler. It must not mention
  `capnp` at all.
* No `warning: manifest has no documentation, homepage or repository` (the
  metadata is in place now).
* No `warning: manifest has no license, license-file, or readme` — `LICENSE-MIT`,
  `LICENSE-APACHE` and `README.md` are in the package.
* The file list must contain the pre-generated bindings (`src/generated/…`) and the
  schemas (`schema/…`) if variant (a)/(c) is adopted.

Then, and only then:

```sh
cargo publish          # publishes smart-protocol 0.1.0
```

Verify: `curl -sS -o /dev/null -w '%{http_code}\n' https://crates.io/api/v1/crates/smart-protocol`
→ **200**, and `cargo install smart-protocol --version 0.1.0` must succeed on a
machine without `capnp`.

### Step 2 — the client crate (`smart-cli`, in `smart-cli-ng`)

```sh
cd /home/lufuno/smart/smart-cli-ng

# 0. replace the path dependency with a version dependency
#    smart-protocol = { version = "0.1", default-features = false, features = [...] }

cargo build -j6
cargo package --allow-dirty -j6
cargo package --list --allow-dirty
cargo publish --dry-run
```

Check in the dry-run output: the `Verifying` build must resolve `smart-protocol`
**from the registry** (the log names the crates.io download, not
`../smart-protocol-rs`), and the package size must stay small — the client
inherits the contract crate's size from the registry, not from its own package.

```sh
cargo publish
cargo install smart-cli --version 0.1.0 && smart --version
```

### Step 3 — the host crate (`smart-lib`, in `smart-lib-ng`)

```sh
cd /home/lufuno/smart/smart-lib-ng

cargo build -j6
cargo package --allow-dirty -j6
cargo package --list --allow-dirty
cargo publish --dry-run
cargo publish
```

Same checks as step 2: the dependency on `smart-protocol` resolves by version from
crates.io, and the dry-run verification build is green.

### Never

* `cargo publish` without `--dry-run` first.
* `cargo publish --workspace`, `cargo publish --all-features` — one crate at a
  time, `-j6`, never `--workspace` (this box OOMs).
* Publishing before the name check of step 0.

---

## 6. Follow-up: pre-generated bindings

**Goal:** the default build path includes the committed generated tree and never
invokes `capnp`; build-time codegen stays available for development; feature
gating per schema family is preserved, so
`--no-default-features --features schema-network` still compiles only the network
family and the schemas it transitively imports.

**Shipped artifacts** (produced by `scripts/regen-bindings.sh`, committed):

```
src/generated/bindings/<family>_capnp.rs   89 files, one per schema family
src/generated/schema_modules.rs             the per-feature module tree
schema/*.capnp                              the canonical schemas (variant C)
```

**The module tree** (what `lib.rs` would include) is already emitted by the
release script. Each family is gated by its own feature; a schema with no feature
of its own is gated by the families that import it:

```rust
pub mod schema {
    #[cfg(feature = "schema-network")]
    pub mod network_capnp { include!("bindings/network_capnp.rs"); }
    #[cfg(any(feature = "schema-screenlock", feature = "schema-ime",
               feature = "schema-shell", feature = "schema-session"))]
    pub mod compositor_capnp { include!("bindings/compositor_capnp.rs"); }
    // foundation: always compiled, never gated
    pub mod capability_capnp { include!("bindings/capability_capnp.rs"); }
}
```

**Variant C — recommended: `lib.rs` does not change, `build.rs` swaps "compile"
for "copy".** `build.rs` still computes the enabled set and its transitive
imports exactly as today, still writes `schema_modules.rs` and `contract.rs` into
`OUT_DIR` (so `contract.rs` keeps being generated from the canonical sources, and
the public API does not change), and only the *source* of the `.rs` files changes:

```rust
// build.rs — the only behavioural change
let binary_version = if codegen_enabled() {
    let version = capnp_version(&binary);
    compile(&binary, &schema_dir, &out_dir, &files, &version);
    post_process_dir(&out_dir);
    version
} else {
    copy_pregenerated(&manifest_dir, &out_dir, &files);
    "pre-generated".to_string()
};
```

plus the `codegen` feature in `Cargo.toml` (`codegen = []`) and the helper
`copy_pregenerated()` that copies `src/generated/bindings/<family>_capnp.rs` into
`OUT_DIR` for the compiled set. `scripts/regen-bindings.sh` prints this exact
patch (as a `diff -u` against the current files) and self-checks that it applies
cleanly.

**Variant A — the committed tree included directly by `lib.rs`:**

```rust
// lib.rs
include!("generated/schema_modules.rs");
include!("generated/contract.rs");
```

This is smaller, but it needs `contract.rs` split per schema family: its
interface arms reference `crate::schema::<family>_capnp::…`, so an arm for a
disabled family would not compile. Variant C avoids that problem entirely by
regenerating `contract.rs` from the shipped schemas at build time.

**The development path stays:** `cargo build --features codegen` (or pointing
`$SMART_SCHEMA_DIR` at a working tree) keeps the build-time `capnp` codegen, so a
schema change is still "edit the schema, build, see the new bindings".

**Verification of the follow-up (must pass before `publish = true`):**

```sh
# 1. the crate builds without capnp, with one family
CARGO_TARGET_DIR=/tmp/t cargo build -j6 --no-default-features --features std,schema-network

# 2. it builds in a sandbox with NO capnp on PATH and no schema tree outside the crate
#    (the bwrap reproduction from section 3, applied to the new .crate)

# 3. only the enabled family is compiled
#    (check the OUT_DIR contents: one <family>_capnp.rs per compiled family)

# 4. cargo package --list shows the bindings and the schemas in the package
```

---

## 7. Gaps found while preparing this crate (not fixed in this pass)

| Finding | Where | Action |
| --- | --- | --- |
| `schema-search` is a **dangling feature**: there is no `search.capnp` in the contract tree, so `cargo build --features schema-search` panics in `build.rs` ("schema file(s) not found"). | `Cargo.toml:82` | Either add `search.capnp` to the contract or drop the feature. Charter law: a feature is a schema family — a feature without a family is a lie. |
| 5 schemas have **no feature of their own** and are imported by nobody: `app`, `display`, `framebuffer`, `service`, `windowmanager`. They are unreachable from any feature today. | contract tree vs `Cargo.toml` | Decide: give them features (`schema-app`, …) or record them as deliberately excluded. `scripts/regen-bindings.sh` reports them on every run. |
| The contract repository has **no LICENSE files** although its README declares "MIT OR Apache-2.0". | `smart-protocol-official/` | Copy the same `LICENSE-MIT` + `LICENSE-APACHE` pair this crate now carries. |
| `documentation = "https://docs.rs/smart-protocol"` is not live yet (HTTP 404 as of 2026-10-29); it becomes live at the first publish. | `Cargo.toml` | Nothing to do — it is the registry's own docs host for this crate name. |
| The crate's `Cargo.toml` still declares `publish = false`. | `Cargo.toml` | Flip to `true` only after the follow-up restructure passes the verification in section 6. |
