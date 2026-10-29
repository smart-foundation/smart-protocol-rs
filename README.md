# smart-protocol

Generated [Cap'n Proto](https://capnproto.org) bindings for the **smart-protocol**
contract — the one crate that carries the whole contract.

The contract is the design: 89 schemas, 303 interfaces, one wire format, zero frozen
nouns. This crate is the Rust view of it — not a second contract, not a subset, and
not an implementation of anything. Clients and hosts depend on this crate and on
nothing else; they never name each other.

* **One crate for the whole contract.** Every schema family lives here. There is no
  `smart-protocol-network` crate to version separately, and no family can drift away
  from the others.
* **A feature is a schema family.** `schema-network` compiles the `network` family
  (and exactly the schemas it transitively imports). You pay only for what you
  enable: a client that speaks one family compiles one family.
* **The contract is MIT OR Apache-2.0, your choice.** This crate carries the same
  license as the contract it mirrors.

## Status

**Not published yet — on purpose.** The crate's build script currently compiles the
canonical schemas at build time with the system `capnp` compiler, and a crates.io
build sandbox has no such compiler. Publishing it as-is would produce a crate that
cannot be built by its users, which would also break `cargo install smart-cli`.
The publish runbook, the evidence and the planned fix are in
[`docs/PUBLISHING.md`](docs/PUBLISHING.md).

Until then, build it from a checkout of this repository with the `capnp` 1.4.0
compiler installed and the contract's schema tree available (see
`build.rs` for the lookup order, or set `$SMART_SCHEMA_DIR`).

## Using it

```toml
[dependencies]
smart-protocol = { version = "0.1", default-features = false, features = ["std", "schema-network"] }
```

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

`build.rs` is the only producer. It resolves the canonical schema tree
(`$SMART_SCHEMA_DIR`, else `../smart-protocol-official/schema`, else the
documented absolute path), computes the union of the foundation schemas and the
enabled `schema-*` families plus their transitive imports, and drives the system
`capnp` compiler (1.4.0) through the `capnpc` crate (0.27) to emit the Rust
bindings into `OUT_DIR`. It then writes two generated files next to them:

* `schema_modules.rs` — the `pub mod schema { … }` tree, one module per compiled
  family (a family whose feature is off has no module at all);
* `contract.rs` — the canonical schema ids, struct field lists, interface type ids
  and method ids, parsed from the contract source, so nothing in the contract is
  ever hand-written in Rust.

The core is `no_std` + `alloc`; the `std` feature turns on the `capnp` runtime's
`std` support. The crate itself has no runtime dependency beyond `capnp`.

## Regenerating the bindings

```sh
scripts/regen-bindings.sh [OUT_DIR]
```

The script regenerates the bindings of every schema family into a target directory
(default `target/generated-bindings`), emits the per-feature module tree, measures
the result and prints the follow-up patch. It writes no tracked file. It assumes
the system `capnp` 1.4.0 compiler is installed.

## The contract

The contract itself — the schemas, the validator, the doctrine — lives in
[`smart-protocol-official`](https://github.com/smart-foundation/smart-protocol-official).
This crate is generated from it and follows it.

## License

MIT OR Apache-2.0, at your option.

* [`LICENSE-MIT`](LICENSE-MIT)
* [`LICENSE-APACHE`](LICENSE-APACHE)
