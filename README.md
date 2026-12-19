# smart-protocol

Generated [Cap'n Proto](https://capnproto.org) bindings for the **smart-protocol**
contract — the one crate that carries the whole contract.

The contract is the design: 90 schemas, 308 interfaces, 51,362 lines, one wire format, zero frozen
nouns. This crate is the Rust view of it — not a second contract, not a subset, and
not an implementation of anything. Clients and hosts depend on this crate and on
nothing else; they never name each other.

* **One crate for the whole contract.** Every schema family lives here. There is no
  `smart-protocol-network` crate to version separately, and no family can drift away
  from the others.
* **A feature is a schema family.** `schema-network` compiles the `network` family
  (and exactly the schemas it transitively imports). You pay only for what you
  enable: a client that speaks one family compiles one family.
* **Source available under BUSL-1.1.** This crate carries the same license
  as the contract it mirrors; see [`LICENSE`](LICENSE).

## Status

**Publishable, and verified as such.** The crate is `publish = true` and its
build needs **no `capnp` binary and no schema tree outside the package**: the
canonical schemas (`schema/*.capnp`) and the capnp compiler's own intermediate
representation (`codegen/*_capnp.bin`, a serialized `CodeGeneratorRequest`) are
committed here, and `build.rs` feeds those requests to
`capnpc::codegen::CodeGenerationCommand` — public API of the `capnpc` crate.

The proof: the packaged `.crate` was extracted to a temp directory outside this
repository and built with the default feature set while `capnp` was absent from
`PATH` (and absent from the filesystem), the sibling schema tree was masked and
the network was cut. It built green. The exact commands and output are in
[`docs/PUBLISHING.md`](docs/PUBLISHING.md).

**Released as `v0.1.0` (19 Dec 2026).** The release is published on GitHub with the
packaged `.crate` attached: https://github.com/smart-foundation/smart-protocol-rs/releases/tag/v0.1.0
The contract tree itself is released beside it:
https://github.com/smart-foundation/smart-protocol-official/releases/tag/v0.1.0

**Not on crates.io yet**: that is one command away once a crates.io token exists,
and the runbook for it is in [`docs/PUBLISHING.md`](docs/PUBLISHING.md). Until
then the crate installs straight from this repository, no account needed.

## Using it

```toml
[dependencies]
smart-protocol = { git = "https://github.com/smart-foundation/smart-protocol-rs", default-features = false, features = ["std", "schema-network"] }
```

Once the crate is on crates.io, the same dependency becomes
`smart-protocol = { version = "0.1", ... }`.

```rust
use smart_protocol::schema::network_capnp::network;

// the generated params/result types of a contract method
let params = network::get_status_params::Builder::new(client);
```

Each family is exposed as `smart_protocol::schema::<family>_capnp`. The generated
lookup tables — canonical schema ids, struct field lists, interface type ids and
method ids — are generated from the contract source, never hand-written:

```rust
smart_protocol::contract::schema_id("network");          // Option<u64>
smart_protocol::contract::fields_of("ProxyConfig");      // Option<&[&str]>
smart_protocol::contract::interface_named("Network");    // Option<InterfaceInfo>
smart_protocol::contract::method_id("network", "Network", "getStatus");
```

## Features

| Feature | Meaning |
| --- | --- |
| `std` | The `capnp` runtime with `std`; without it the crate is `no_std` + `alloc`. |
| `schema-<family>` | Compile exactly that schema family (and the schemas it imports). |
| `domain-<family>` | Alias of `schema-<family>`, for the domain vocabulary. |
| `default` | `schema-network` + `std`. |

The full family list is the `schema-*` feature list in
[`Cargo.toml`](Cargo.toml). The `abi`, `capability`, `cli` and `types` foundation
schemas are always compiled: they are the contract's own plumbing.

## How the bindings are produced

`build.rs` is the only producer. It computes the union of the foundation schemas
(`abi`, `capability`, `cli`, `types`) and the enabled `schema-*` families plus
their transitive imports, and emits the Rust bindings into `OUT_DIR`. There are
two paths, and they emit byte-identical Rust:

* **Default (published) path — no external `capnp` binary.** The crate ships the
  canonical schemas (`schema/*.capnp`) and, for each of them, the capnp
  compiler's own intermediate representation: a serialized `CodeGeneratorRequest`
  (`codegen/<family>_capnp.bin`). A request *is* the parsed schema, ready for a
  plugin — the exact bytes `capnp compile -o-` writes. `build.rs` feeds each
  request to `capnpc::codegen::CodeGenerationCommand` (public API of the `capnpc`
  crate), so a crates.io build sandbox — no `capnp` binary, no schema tree
  outside the package — produces the same bindings a developer gets.
* **Development path — the `codegen` feature.** `cargo build --features codegen`
  compiles the schemas with the system `capnp` binary (through
  `capnpc::CompilerCommand`), against `$SMART_SCHEMA_DIR` if set, else the
  packaged `schema/` tree, else `../smart-protocol-official/schema`. This keeps
  "edit the schema, build, see the new bindings" working against a working tree.

Either way `build.rs` also writes two generated files next to the bindings:

* `schema_modules.rs` — the `pub mod schema { … }` tree, one module per compiled
  family (a family whose feature is off has no module at all);
* `contract.rs` — the canonical schema ids, struct field lists, interface type ids
  and method ids, parsed from the contract source, so nothing in the contract is
  ever hand-written in Rust.

The core is `no_std` + `alloc`; the `std` feature turns on the `capnp` runtime's
`std` support. The crate itself has no runtime dependency beyond `capnp`.

## Regenerating the bindings

```sh
scripts/regen-bindings.sh                     # verify the committed artifacts
scripts/regen-bindings.sh network             # regenerate ONE family + prove it
scripts/regen-bindings.sh --check-paths types # prove the two paths, write nothing
```

The script never regenerates everything: the capnp output for an unchanged
schema is byte-identical, so the committed artifacts stay valid until a schema
actually changes. With no arguments it is a **stale-artifact check** — it
compares every vendored schema against the canonical tree and every committed
request against a fresh `capnp compile -o-`, and writes nothing. Named families
are regenerated (vendored schema copy + committed request) and then both build
paths are built and byte-compared, one family per build. It needs no network
(every cargo invocation runs `--offline`).

## The contract

The contract itself — the schemas, the validator, the doctrine — lives in
[`smart-protocol-official`](https://github.com/smart-foundation/smart-protocol-official).
This crate is generated from it and follows it.

## License

Source available under the Business Source License 1.1 (BUSL-1.1); see
[`LICENSE`](LICENSE).
