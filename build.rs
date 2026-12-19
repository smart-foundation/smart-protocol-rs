// SPDX-License-Identifier: Busl-1.1
//! Feature-gated codegen driver for smart-protocol — the mechanical proof of
//! charter law #2 (you pay only for what you enable) and the only reason a
//! command's surface can be generated FROM the contract.
//!
//! It is a direct PORT of the sibling implementation's `build.rs` approach (the
//! alloc-import post-processing and the transitive-import schema set), but
//! this crate stands entirely on its own: it reads the canonical schema dir
//! (read-only), compiles exactly the union of foundation + the enabled
//! `schema-*` features' schemas + their transitive imports, and generates its
//! OWN bindings into `OUT_DIR`. There is no dependency on an implementation crate in any
//! form (the architecture law).
//!
//! What it emits (all into `OUT_DIR`, regenerated every build):
//!   * the capnp-generated `<stem>_capnp.rs` files;
//!   * `schema_modules.rs`  — the `pub mod schema { … }` tree `lib.rs` includes;
//!   * `contract.rs`        — schema-id lookups + per-struct field lists, both
//!                            parsed from the canonical source, so the
//!                            selector's "valid fields" list and the wire's
//!                            interfaceId are GENERATED, never hand-written.
//!
//! ── The two build paths ────────────────────────────────────────────────
//!
//! **DEFAULT (published) PATH — no external `capnp` binary.** The crate ships
//! the canonical schemas (`schema/*.capnp`) and, for every one of them, the
//! capnp compiler's own intermediate representation: a serialized
//! `CodeGeneratorRequest` (`codegen/<stem>.bin`). A request IS the parsed
//! schema, ready for a plugin — the exact bytes `capnp compile -o-` writes.
//! `capnpc::codegen::CodeGenerationCommand` (PUBLIC API of the `capnpc`
//! crate, already a build-dependency) turns a request straight into the same
//! Rust the binary would have produced, because it is the same crate and the
//! same version doing the same work. So a crates.io build sandbox — which has
//! no `capnp` binary and no schema tree outside the package — still gets the
//! bindings, and the build never spawns an external process.
//!
//! **DEVELOPMENT PATH — `--features codegen`.** The system `capnp` binary
//! compiles the schemas directly (through `capnpc::CompilerCommand`). This
//! keeps "edit the schema, build, see the new bindings" working against a
//! working tree. Both paths emit BYTE-IDENTICAL Rust; `scripts/regen-bindings.sh`
//! checks that for all 89 families.
//!
//! Schema source (read-only input, never modified):
//!   * the DEFAULT path reads the packaged `schema/` tree (the crate is
//!     self-sufficient — nothing outside the package is needed);
//!   * the `codegen` path reads `$SMART_SCHEMA_DIR` if set (hermetic /
//!     vendored builds; a set-but-wrong value is a loud failure), then the
//!     packaged `schema/` tree, then
//!     `<manifest dir>/../smart-protocol-official/schema`.

use std::collections::BTreeSet;
use std::path::{Path, PathBuf};

/// Foundation schemas: never feature-gated, always compiled. Their own imports
/// (`types.capnp` only) are pulled in by `schema_set`. `cli.capnp` is the CLI's
/// registry contract (the availability honesty law reads `listUnavailable` from
/// it), so it too is always compiled — it depends only on types.capnp.
const FOUNDATION: [&str; 4] = ["abi.capnp", "capability.capnp", "cli.capnp", "types.capnp"];

/// The capnp triad, as declared in `Cargo.toml`.
const CAPNP_VERSION: &str = "0.27.2";
const CAPNPC_VERSION: &str = "0.27.0";

/// Module holding the capnp-generated code (see `crate::schema`).
const SCHEMA_MODULE: &str = "schema";

/// The directory (inside the package) holding the canonical schemas.
const PACKAGED_SCHEMA_DIR: &str = "schema";

/// The directory (inside the package) holding the committed capnp
/// `CodeGeneratorRequest` files — one per schema family.
const PACKAGED_REQUEST_DIR: &str = "codegen";

fn main() {
    let manifest_dir = PathBuf::from(env("CARGO_MANIFEST_DIR"));
    let out_dir = PathBuf::from(env("OUT_DIR"));
    let codegen = codegen_enabled();
    let schema_dir = if codegen {
        development_schema_dir(&manifest_dir)
    } else {
        packaged_schema_dir(&manifest_dir)
    };

    let enabled = enabled_schemas();
    let files = schema_set(&schema_dir, &enabled);

    for file in &files {
        println!(
            "cargo::rerun-if-changed={}",
            schema_dir.join(file).display()
        );
        if !codegen {
            println!(
                "cargo::rerun-if-changed={}",
                request_path(&manifest_dir, file).display()
            );
        }
    }
    println!("cargo::rerun-if-changed=build.rs");
    println!("cargo::rerun-if-env-changed=SMART_SCHEMA_DIR");
    println!("cargo::rerun-if-env-changed=CAPNP");

    let binary_version = if codegen {
        let binary = std::env::var("CAPNP").unwrap_or_else(|_| "capnp".to_string());
        let version = capnp_version(&binary);
        compile(&binary, &schema_dir, &out_dir, &files, &version);
        post_process_dir(&out_dir);
        version
    } else {
        generate_from_requests(&manifest_dir, &out_dir, &files);
        post_process_dir(&out_dir);
        request_capnp_version(&manifest_dir, &files)
    };
    write_schema_modules(&out_dir, &files, &binary_version);
    write_contract(&out_dir, &schema_dir, &files, &binary_version);
    if codegen {
        println!(
            "cargo::warning=smart-protocol: compiled {} schema file(s) for [{}]",
            files.len(),
            enabled.join(", ")
        );
    } else {
        println!(
            "cargo::warning=smart-protocol: generated {} schema module(s) from the committed \
             capnp CodeGeneratorRequest(s) for [{}]",
            files.len(),
            enabled.join(", ")
        );
    }
}

fn env(key: &str) -> String {
    std::env::var(key).unwrap_or_else(|e| panic!("build.rs: {key} not set: {e}"))
}

/// The `codegen` feature keeps the build-time capnp path available for
/// development against a working schema tree. WITHOUT it the build never
/// spawns an external process: it feeds the committed
/// `CodeGeneratorRequest` files to the `capnpc` crate's public codegen API.
fn codegen_enabled() -> bool {
    std::env::var_os("CARGO_FEATURE_CODEGEN").is_some()
}

/// The schemas shipped INSIDE the package: the crate is self-sufficient, so
/// this is the only tree the published build needs.
fn packaged_schema_dir(manifest_dir: &Path) -> PathBuf {
    let dir = manifest_dir.join(PACKAGED_SCHEMA_DIR);
    if !dir.is_dir() {
        panic!(
            "build.rs: the packaged schema tree is missing: {}\n  \
             The published crate ships the canonical schemas — re-run \
             scripts/regen-bindings.sh to restore them.",
            dir.display()
        );
    }
    dir
}

/// The schema directory of the DEVELOPMENT path (candidate order mirrors the
/// sibling implementation's).
///
/// A set-but-wrong `SMART_SCHEMA_DIR` is a loud failure, not a silent
/// fallback: a build that quietly used a different schema revision than the
/// one the caller named is worse than a build that stops. No machine's
/// absolute path lives in this crate: a published package must not name one
/// person's directory.
fn development_schema_dir(manifest_dir: &Path) -> PathBuf {
    if let Some(dir) = std::env::var_os("SMART_SCHEMA_DIR") {
        let path = PathBuf::from(&dir);
        if path.is_dir() {
            return path.canonicalize().unwrap_or(path);
        }
        panic!(
            "build.rs: SMART_SCHEMA_DIR is set to {dir:?} but that is not a \
             directory. Fix the variable or unset it to use the packaged \
             schema tree."
        );
    }
    let candidates = [
        manifest_dir.join(PACKAGED_SCHEMA_DIR),
        manifest_dir.join("../smart-protocol-official/schema"),
    ];
    for candidate in candidates {
        if let Ok(dir) = candidate.canonicalize() {
            if dir.is_dir() {
                return dir;
            }
        }
    }
    panic!(
        "build.rs: cannot find the schema tree (tried: \
         $SMART_SCHEMA_DIR, <manifest>/schema, \
         <manifest>/../smart-protocol-official/schema)."
    );
}

/// The committed capnp `CodeGeneratorRequest` of one schema family: the
/// compiler's own intermediate representation, ready for a plugin.
fn request_path(manifest_dir: &Path, file: &str) -> PathBuf {
    manifest_dir
        .join(PACKAGED_REQUEST_DIR)
        .join(format!("{}.bin", schema_module_name(file)))
}

/// Generate the Rust bindings of the compiled set from the committed capnp
/// `CodeGeneratorRequest` files — the PUBLIC API of the `capnpc` crate, no
/// `capnp` binary, no schema tree outside the package.
///
/// This is exactly what `capnpc::CompilerCommand` does internally: it spawns
/// `capnp compile -o- …` and pipes the request (the very bytes committed
/// here) into the same `CodeGenerationCommand`. The emitted Rust is
/// byte-identical.
fn generate_from_requests(manifest_dir: &Path, out_dir: &Path, files: &[String]) {
    for file in files {
        let request = request_path(manifest_dir, file);
        let mut input = std::fs::File::open(&request).unwrap_or_else(|e| {
            panic!(
                "build.rs: cannot open the committed capnp CodeGeneratorRequest {}: {e}\n  \
                 Regenerate it with scripts/regen-bindings.sh, or build with \
                 `--features codegen`.",
                request.display()
            )
        });
        let mut command = capnpc::codegen::CodeGenerationCommand::new();
        command
            .output_directory(out_dir)
            .default_parent_module([SCHEMA_MODULE.to_string()].to_vec());
        command.run(&mut input).unwrap_or_else(|e| {
            panic!(
                "build.rs: capnp code generation failed for {file} from {}: {e:?}\n  \
                 (codegen: capnpc {CAPNPC_VERSION}; runtime: capnp {CAPNP_VERSION})",
                request.display()
            )
        });
    }
}

/// The capnp compiler version recorded IN the committed requests — so the
/// generated files carry the same triad line the `codegen` path records from
/// the binary itself.
fn request_capnp_version(manifest_dir: &Path, files: &[String]) -> String {
    for file in files {
        let request = request_path(manifest_dir, file);
        let mut input = std::fs::File::open(&request).unwrap_or_else(|e| {
            panic!(
                "build.rs: cannot open the committed capnp CodeGeneratorRequest {}: {e}",
                request.display()
            )
        });
        let message = capnp::serialize::read_message(
            &mut input,
            capnp::message::ReaderOptions::new(),
        )
        .unwrap_or_else(|e| {
            panic!(
                "build.rs: {} is not a readable capnp message: {e}",
                request.display()
            )
        });
        let request_reader = message
            .get_root::<capnp::schema_capnp::code_generator_request::Reader>()
            .unwrap_or_else(|e| {
                panic!(
                    "build.rs: {} is not a capnp CodeGeneratorRequest: {e}",
                    request.display()
                )
            });
        let version = request_reader.get_capnp_version().unwrap_or_else(|e| {
            panic!(
                "build.rs: {} carries no capnp compiler version: {e}",
                request.display()
            )
        });
        return format!(
            "Cap'n Proto version {}.{}.{}",
            version.get_major(),
            version.get_minor(),
            version.get_micro()
        );
    }
    "Cap'n Proto version unknown".to_string()
}

/// The schema files of the enabled `schema-*` features, derived from
/// `CARGO_FEATURE_SCHEMA_*`. `schema-network` -> `network.capnp`; dashes become
/// underscores (unambiguous: no schema filename contains a dash).
///
/// Some feature names are ALIASES for a group of families rather than one
/// family: `schema-search` covers `system_search` and `runtime_search`, and
/// the contract tree has no `search.capnp`. The alias table says so
/// explicitly, so an alias never turns into a file that does not exist and
/// never panics the build.
const FEATURE_ALIASES: &[(&str, &[&str])] = &[("search", &["system_search", "runtime_search"])];

fn enabled_schemas() -> Vec<String> {
    let mut stems: Vec<String> = Vec::new();
    for (key, value) in std::env::vars() {
        if value != "1" {
            continue;
        }
        let Some(flag) = key.strip_prefix("CARGO_FEATURE_SCHEMA_") else {
            continue;
        };
        if flag.is_empty() {
            continue;
        }
        // Cargo already spells feature env vars `_`-separated, so one in-place lowercase
        // IS the whole transform. The removed lower → dash → underscore round trip was
        // an identity that spent three further heap allocations per feature.
        let mut stem = flag.to_owned();
        stem.make_ascii_lowercase();
        if let Some((_, families)) = FEATURE_ALIASES.iter().find(|(name, _)| *name == stem) {
            for family in *families {
                stems.push(format!("{family}.capnp"));
            }
            continue;
        }
        stem.push_str(".capnp");
        stems.push(stem);
    }
    stems.sort();
    stems.dedup();
    stems
}

/// The exact schema set to compile: foundation + enabled schemas + transitive
/// imports. A missing import is a hard error naming the requester.
fn schema_set(schema_dir: &Path, enabled: &[String]) -> Vec<String> {
    let mut queue: Vec<String> = FOUNDATION.iter().map(|f| f.to_string()).collect();
    queue.extend(enabled.iter().cloned());
    let mut found: BTreeSet<String> = BTreeSet::new();
    let mut missing: Vec<String> = Vec::new();

    while let Some(file) = queue.pop() {
        if !found.insert(file.clone()) {
            continue;
        }
        assert!(
            !file.contains('/') && !file.contains("..") && file.ends_with(".capnp"),
            "build.rs: refusing to compile schema path `{file}`"
        );
        let path = schema_dir.join(&file);
        if !path.is_file() {
            missing.push(file);
            continue;
        }
        let source = std::fs::read_to_string(&path)
            .unwrap_or_else(|e| panic!("build.rs: cannot read {}: {e}", path.display()));
        for import in imported_schema_files(&source) {
            assert!(
                !import.contains('/') && !import.contains(".."),
                "build.rs: {} imports `{import}` which escapes the schema dir",
                path.display()
            );
            if !found.contains(&import) {
                queue.push(import);
            }
        }
    }
    if !missing.is_empty() {
        panic!("build.rs: schema file(s) not found in {}: {}", schema_dir.display(), missing.join(", "));
    }
    found.into_iter().collect()
}

/// Run the system `capnp` binary via `capnpc` over exactly `files`, generating
/// Rust into `out_dir`.
fn compile(binary: &str, schema_dir: &Path, out_dir: &Path, files: &[String], binary_version: &str) {
    let mut command = capnpc::CompilerCommand::new();
    command
        .capnp_executable(binary)
        .src_prefix(schema_dir)
        .import_path(schema_dir)
        .default_parent_module([SCHEMA_MODULE.to_string()].to_vec())
        .output_path(out_dir);
    for file in files {
        command.file(schema_dir.join(file));
    }
    command.run().unwrap_or_else(|e| {
        panic!(
            "build.rs: capnp compile failed (binary: {binary} {binary_version}; \
             codegen: capnpc {CAPNPC_VERSION}; runtime: capnp {CAPNP_VERSION}) \
             over {} file(s) in {}:\n{e:?}",
            files.len(),
            schema_dir.display()
        )
    });
}

/// Emit `OUT_DIR/schema_modules.rs`: the `pub mod schema { pub mod <stem>_capnp
/// { include!(...) } }` tree `lib.rs` includes. One module per compiled file,
/// and nothing else — so a family whose feature is off has NO module here.
fn write_schema_modules(out_dir: &Path, files: &[String], binary_version: &str) {
    let mut out = String::new();
    out.push_str(&format!(
        "// @generated by build.rs — DO NOT EDIT.\n// triad: {binary_version} | capnpc {CAPNPC_VERSION} | capnp {CAPNP_VERSION}\n\
         // compiled ({}): {}\n",
        files.len(),
        files.join(" ")
    ));
    out.push_str("pub mod schema {\n    #![allow(missing_docs)]\n    #![allow(clippy::all)]\n");
    for file in files {
        let module = schema_module_name(file);
        out.push_str(&format!(
            "    pub mod {module} {{ include!(concat!(env!(\"OUT_DIR\"), \"/{module}.rs\")); }}\n"
        ));
    }
    out.push_str("}\n");
    std::fs::write(out_dir.join("schema_modules.rs"), out)
        .unwrap_or_else(|e| panic!("build.rs: cannot write schema_modules.rs: {e}"));
}

/// Emit `OUT_DIR/contract.rs`: the GENERATED lookups the CLI depends on.
///
/// 1. `schema_id(stem)` — the canonical id (`@0x…` line) per schema, used as
///    the schema identity and printed by `--verbose`.
/// 2. `fields_of(struct_name)` — the ordered field names of every struct the
///    enabled schemas declare, so the selector's "unknown field" usage error
///    names the VALID fields from the schema rather than a hand-list (law).
/// 3. `interface_by_name` / `interface_by_schema_id` — the contract INTERFACE
///    a command names, with the capnp **interface type id** taken from the
///    generated bindings (never a hand-written constant).
/// 4. `methods_of` / `method_id` — the methods of an interface and the capnp
///    **method id** each one carries, parsed from the canonical source: the
///    dispatcher resolves a command's method by NAME, so no ordinal is ever
///    hand-written in the CLI.
fn write_contract(out_dir: &Path, schema_dir: &Path, files: &[String], binary_version: &str) {
    let mut ids = String::new();
    let mut field_arms = String::new();
    let mut stem_arms = String::new();
    let mut interface_arms = String::new();
    let mut named_arms = String::new();
    let mut method_arms = String::new();
    let mut compiled = String::new();
    // Names already emitted, so "first declaration wins" is a set lookup instead of a
    // substring scan of the whole text built so far (which was quadratic in it).
    let mut emitted_fields: BTreeSet<String> = BTreeSet::new();
    let mut emitted_interfaces: BTreeSet<String> = BTreeSet::new();

    for file in files {
        let stem = schema_file_to_stem(file);
        let path = schema_dir.join(file);
        let source = std::fs::read_to_string(&path)
            .unwrap_or_else(|e| panic!("build.rs: cannot read {}: {e}", path.display()));
        if let Some(id) = schema_id_of(&source) {
            ids.push_str(&format!("    \"{stem}\" => Some({id}),\n"));
            stem_arms.push_str(&format!("    {id} => Some(\"{stem}\"),\n"));
            compiled.push_str(&format!("    (\"{stem}\", {id}),\n"));
        }
        for (name, names) in struct_fields(&source) {
            // A struct name can be declared by more than one schema (the
            // contract's `ProxyConfig` lives in both network.capnp and
            // web.capnp, by design). The first declaration wins so the match
            // stays exhaustive WITHOUT an unreachable arm; a selector over a
            // colliding name names the first schema's fields, and the
            // command supplies its own accessor for whatever it lists.
            if emitted_fields.insert(name.clone()) {
                let list = names
                    .iter()
                    .map(|n| format!("\"{n}\""))
                    .collect::<Vec<_>>()
                    .join(", ");
                field_arms.push_str(&format!("    \"{name}\" => Some(&[{list}]),\n"));
            }
        }
        // The INTERFACES this schema declares, with their methods.
        let module = schema_module_name(file);
        for (interface, methods) in interface_methods(&source) {
            let snake = camel_to_snake_case(&interface);
            let client = format!("crate::schema::{module}::{snake}::Client");
            let info = format!(
                "InterfaceInfo {{ stem: \"{stem}\", name: \"{interface}\", \
                 type_id: <{client} as ::capnp::traits::HasTypeId>::TYPE_ID }}"
            );
            interface_arms.push_str(&format!("        (\"{stem}\", \"{interface}\") => Some({info}),\n"));
            // The same interface, reachable by its name alone: the first
            // schema that declares a name wins, exactly as `fields_of` does.
            if emitted_interfaces.insert(interface.clone()) {
                named_arms.push_str(&format!("        \"{interface}\" => Some({info}),\n"));
            }
            let list = methods
                .iter()
                .map(|(name, ordinal)| format!("(\"{name}\", {ordinal})"))
                .collect::<Vec<_>>()
                .join(", ");
            method_arms.push_str(&format!(
                "        (\"{stem}\", \"{interface}\") => &[{list}],\n"
            ));
        }
    }

    let out = format!(
        "// @generated by build.rs — DO NOT EDIT.\n\
         // triad: {binary_version} | capnpc {CAPNPC_VERSION} | capnp {CAPNP_VERSION}\n\n\
         pub mod contract {{\n\
         /// A contract interface, by identity: the schema it lives in, the\n\
         /// name the schema gives it, and the capnp INTERFACE TYPE ID the\n\
         /// generated bindings assign to it.\n\
         #[derive(Clone, Copy, Debug, PartialEq, Eq)]\n\
         pub struct InterfaceInfo {{\n\
         /// The schema stem the interface lives in (\"network\", \"dns\", …).\n\
         pub stem: &'static str,\n\
         /// The interface name, as the schema spells it (\"Network\").\n\
         pub name: &'static str,\n\
         /// The capnp interface type id (what an RPC call carries).\n\
         pub type_id: u64,\n\
         }}\n\n\
         /// The canonical schema id (`@0x…`) per schema stem.\n\
         pub fn schema_id(stem: &str) -> Option<u64> {{\n    match stem {{\n{ids}        _ => None,\n    }}\n}}\n\n\
         /// The schema stem a canonical schema id names.\n\
         pub fn stem_for_schema_id(id: u64) -> Option<&'static str> {{\n    match id {{\n{stem_arms}        _ => None,\n    }}\n}}\n\n\
         /// The ordered field names of a contract struct, by its schema name.\n\
         /// GENERATED from the canonical source: the selector's \"valid fields\"\n\
         /// usage error reads this, so it can never drift from the contract.\n\
         pub fn fields_of(struct_name: &str) -> Option<&'static [&'static str]> {{\n    match struct_name {{\n{field_arms}        _ => None,\n    }}\n}}\n\n\
         /// The contract interface a command names, by schema stem and name.\n\
         pub fn interface_by_name(stem: &str, interface: &str) -> Option<InterfaceInfo> {{\n    match (stem, interface) {{\n{interface_arms}        _ => None,\n    }}\n}}\n\n\
         /// The contract interface a NAME refers to (the first schema that\n\
         /// declares that name wins, exactly as `fields_of` does).\n\
         pub fn interface_named(interface: &str) -> Option<InterfaceInfo> {{\n    match interface {{\n{named_arms}        _ => None,\n    }}\n}}\n\n\
         /// The methods of a contract interface: the name the schema spells it\n\
         /// and the capnp METHOD ID (the declared ordinal) it carries.\n\
         pub fn methods_of(stem: &str, interface: &str) -> &'static [(&'static str, u16)] {{\n    match (stem, interface) {{\n{method_arms}        _ => &[],\n    }}\n}}\n\n\
         /// The capnp method id of one method of one interface.\n\
         pub fn method_id(stem: &str, interface: &str, method: &str) -> Option<u16> {{\n    methods_of(stem, interface)\n\
        .iter()\n\
        .find(|(name, _)| *name == method)\n\
        .map(|(_, id)| *id)\n\
}}\n\
         \n\
         /// The schemas THIS build speaks, as (stem, canonical schema id).\n\
         /// GENERATED from the compiled set: the ABI handshake declares them,\n\
         /// so the service computes the schema INTERSECTION it agrees on\n\
         /// (abi.capnp: agree on an intersection before either commits to a\n\
         /// call). Nothing here is hand-written.\n\
         pub fn compiled_schemas() -> &'static [(&'static str, u64)] {{\n\
    &[{compiled}    ]\n\
}}\n\
}}\n"
    );
    std::fs::write(out_dir.join("contract.rs"), out)
        .unwrap_or_else(|e| panic!("build.rs: cannot write contract.rs: {e}"));
}

// ═════════════════════════════════════════════════════════════════════════
// Post-processing — PORTED from the sibling implementation's src/codegen/mod.rs. capnp 0.27
// emits bare `Box<..>`, `Vec` and `.to_string()` in interface code; in a
// no_std crate those names are not in scope, so we inject the alloc imports at
// every module boundary of a file that contains interface code. `String` is
// deliberately NOT imported: capnp can generate enum variants named `String`.
// ═════════════════════════════════════════════════════════════════════════

const ALLOC_IMPORTS: &str = "#[allow(unused_imports)]\nuse alloc::boxed::Box;\n\
                             #[allow(unused_imports)]\nuse alloc::string::ToString;\n\
                             #[allow(unused_imports)]\nuse alloc::vec::Vec;\n";

fn post_process_dir(dir: &Path) {
    let entries =
        std::fs::read_dir(dir).unwrap_or_else(|e| panic!("cannot read {}: {e}", dir.display()));
    for entry in entries {
        let Ok(entry) = entry else { continue };
        if entry.path().extension().and_then(|e| e.to_str()) != Some("rs") {
            continue;
        }
        post_process_file(&entry.path());
    }
}

fn post_process_file(path: &Path) {
    let content = std::fs::read_to_string(path)
        .unwrap_or_else(|e| panic!("cannot read {}: {e}", path.display()));
    if let Some(patched) = patch_generated(&content) {
        std::fs::write(path, patched).unwrap_or_else(|e| panic!("cannot write {}: {e}", path.display()));
    }
}

fn patch_generated(content: &str) -> Option<String> {
    if content.contains("alloc::boxed::Box") {
        return None;
    }
    if !content.contains("FromClientHook") && !content.contains("DynClientHook") {
        return None;
    }
    Some(inject_alloc_imports(content))
}

fn inject_alloc_imports(source: &str) -> String {
    let mut result = String::with_capacity(source.len() + ALLOC_IMPORTS.len() * 8);
    let mut in_module = false;
    let mut brace_depth = 0usize;
    let mut waiting_for_inner_attrs = false;

    for line in source.lines() {
        let trimmed = line.trim();
        if trimmed.starts_with("pub mod ") && trimmed.ends_with('{') {
            result.push_str(line);
            result.push('\n');
            in_module = true;
            brace_depth = 1;
            waiting_for_inner_attrs = true;
            continue;
        }
        if in_module {
            if waiting_for_inner_attrs && trimmed.starts_with("#![") {
                result.push_str(line);
                result.push('\n');
                continue;
            }
            if waiting_for_inner_attrs {
                waiting_for_inner_attrs = false;
                result.push_str(ALLOC_IMPORTS);
            }
            brace_depth = brace_depth.saturating_add(trimmed.matches('{').count());
            brace_depth = brace_depth.saturating_sub(trimmed.matches('}').count());
            if brace_depth == 0 {
                in_module = false;
            }
        }
        result.push_str(line);
        result.push('\n');
    }
    result
}

// ═════════════════════════════════════════════════════════════════════════
// Minimal capnp source analysis: imports, schema id, struct field names.
// Comments are stripped first (the contract's prose names *deleted* schemas,
// and a naive match would resurrect them). These mirror the sibling implementation's codegen
// helpers so both consumers read the canonical source the same way.
// ═════════════════════════════════════════════════════════════════════════

/// The schema source as its code-only line slices — BORROWED, never copied. A capnp
/// comment runs to the end of its line, so cutting at `#` is the whole transform, and
/// every caller below only reads lines. The old body returned an owned full copy of the
/// file: ~1.94 MiB (measured) copied once per caller per build.
fn strip_capnp_comments(source: &str) -> impl Iterator<Item = &str> {
    source.lines().map(|line| match line.find('#') {
        Some(idx) => &line[..idx],
        None => line,
    })
}

fn imported_schema_files(source: &str) -> Vec<String> {
    let mut names = Vec::new();
    for line in strip_capnp_comments(source) {
        let mut rest = line;
        while let Some(idx) = rest.find("import") {
            let before = rest[..idx].chars().next_back();
            rest = &rest[idx + "import".len()..];
            if before.is_some_and(char::is_alphanumeric) {
                continue;
            }
            let after = rest.trim_start();
            let Some(quoted) = after.strip_prefix('"') else { continue };
            match quoted.find('"') {
                Some(end) => names.push(quoted[..end].to_string()),
                None => continue,
            }
        }
    }
    names
}

/// The canonical `@0x…;` id of a schema source, as a u64.
fn schema_id_of(source: &str) -> Option<u64> {
    for line in source.lines() {
        let t = line.trim();
        if let Some(rest) = t.strip_prefix("@0x") {
            let hex = rest.trim_end_matches(';').trim();
            if let Ok(id) = u64::from_str_radix(hex, 16) {
                return Some(id);
            }
        }
    }
    None
}

/// Every `struct Name { … }` in a schema source, with the field names declared
/// at its own (first) nesting level. Nested struct/enum/interface bodies are
/// skipped by depth tracking, so their fields never leak into the parent.
/// Union arms and plain fields are both listed — they are all addressable
/// filterable fields of the type.
fn struct_fields(source: &str) -> Vec<(String, Vec<String>)> {
    let mut out: Vec<(String, Vec<String>)> = Vec::new();
    // Stack of (name, fields) for open struct bodies; depth 0 is file scope.
    let mut stack: Vec<(String, Vec<String>)> = Vec::new();

    for line in strip_capnp_comments(source) {
        let t = line.trim();
        // A struct declaration opens a body.
        if let Some(name) = opening_type(t, "struct") {
            stack.push((name, Vec::new()));
        } else if opening_type(t, "enum").is_some()
            || opening_type(t, "interface").is_some()
            || t.starts_with("union")
        {
            // Enums/interfaces/unions open bodies whose members are NOT struct
            // fields; push a sentinel that collects nothing.
            stack.push((String::new(), Vec::new()));
        }

        // Field declaration at the current innermost level: an identifier
        // immediately followed by ` @` — `fieldName @0 :Type;` or `arm @0;`.
        if let Some(top) = stack.last_mut() {
            if !top.0.is_empty() {
                if let Some(field) = field_name(t) {
                    if top.1.iter().all(|existing| existing != &field) {
                        top.1.push(field);
                    }
                }
            }
        }

        // Close braces: a line ending in `}` pops the innermost body.
        let closes = t.matches('}').count() as i32 - t.matches('{').count() as i32;
        // Account for opens on this same line too (rare in this contract).
        let opens = t.matches('{').count();
        if opens == 0 {
            for _ in 0..closes.max(0) {
                if let Some((name, fields)) = stack.pop() {
                    if !name.is_empty() {
                        out.push((name, fields));
                    }
                }
            }
        }
    }
    out
}

/// `struct Name {` / `enum Name {` / `interface Name {` — the opening keyword
/// and a following type name.
fn opening_type(t: &str, keyword: &str) -> Option<String> {
    // `strip_prefix` takes a `Pattern`, so a `&str` keyword matches with no allocation.
    // The removed `or_else` spelled the same test as `"{keyword} "` — an identity that
    // cost one heap allocation per inspected line per keyword.
    let rest = t.strip_prefix(keyword).and_then(|r| r.strip_prefix(' '))?;
    let name: String = rest
        .chars()
        .take_while(|c| c.is_alphanumeric() || *c == '_')
        .collect();
    if name.is_empty() {
        None
    } else {
        Some(name)
    }
}

/// The identifier immediately preceding a field's ` @` ordinal marker.
fn field_name(t: &str) -> Option<String> {
    let at = t.find(" @")?;
    let before = t[..at].trim_end();
    // The identifier is the trailing run of ident chars: locate where that run starts
    // instead of collecting into a Vec, reversing it, and reversing it back.
    let start = before
        .rfind(|c: char| !(c.is_alphanumeric() || c == '_'))
        .map_or(0, |idx| idx + 1);
    let ident = &before[start..];
    if ident.is_empty() {
        None
    } else {
        Some(ident.to_string())
    }
}

/// Every `interface Name { … }` in a schema source, with its methods and the
/// capnp METHOD ID each one carries (its declared ordinal).
///
/// Only the interface's OWN members are read: a nested `struct` body inside
/// an interface would otherwise leak its fields as "methods", so bodies are
/// tracked by depth and only a member at the interface's first level counts.
fn interface_methods(source: &str) -> Vec<(String, Vec<(String, u16)>)> {
    let mut out: Vec<(String, Vec<(String, u16)>)> = Vec::new();
    // (interface name, methods, body depth) — `None` marks a non-interface body.
    let mut stack: Vec<(Option<String>, Vec<(String, u16)>, i32)> = Vec::new();

    for line in strip_capnp_comments(source) {
        let t = line.trim();
        if let Some(name) = opening_type(t, "interface") {
            stack.push((Some(name), Vec::new(), 0));
        } else if opening_type(t, "struct").is_some()
            || opening_type(t, "enum").is_some()
            || t.starts_with("union")
        {
            stack.push((None, Vec::new(), 0));
        }

        // A method at the interface's own level: `name @N (params) -> …;`
        // (depth 1 = directly inside the interface's own braces).
        if let Some((Some(_), methods, depth)) = stack.last_mut() {
            if *depth == 1 {
                if let Some((name, ordinal)) = method_declaration(t) {
                    if !methods.iter().any(|(existing, _)| existing == &name) {
                        methods.push((name, ordinal));
                    }
                }
            }
        }

        let opens = t.matches('{').count() as i32;
        let closes = t.matches('}').count() as i32;
        for _ in 0..opens {
            if let Some(last) = stack.last_mut() {
                last.2 += 1;
            }
        }
        for _ in 0..closes {
            if let Some(last) = stack.last_mut() {
                last.2 -= 1;
            }
            if let Some((name, methods, _)) = stack.pop() {
                if let Some(name) = name {
                    out.push((name, methods));
                }
            }
        }
    }
    out
}

/// A method declaration line: `name @ORDINAL ( …` — the identifier and the
/// ordinal the schema declares. The ordinal IS the capnp method id.
fn method_declaration(t: &str) -> Option<(String, u16)> {
    let name = field_name(t)?;
    let at = t.find(" @")?;
    let after = t[at + 2..].trim_start();
    let digits: String = after.chars().take_while(|c| c.is_ascii_digit()).collect();
    if digits.is_empty() {
        return None;
    }
    // A method declaration opens a parameter list; a plain field does not.
    let rest = after[digits.len()..].trim_start();
    if !rest.starts_with('(') {
        return None;
    }
    let ordinal = digits.parse().ok()?;
    Some((name, ordinal))
}

/// The module name capnp codegen uses for an interface: the interface name in
/// snake case (`CliService` → `cli_service`), exactly as `capnpc` spells it.
fn camel_to_snake_case(name: &str) -> String {
    let mut out = String::with_capacity(name.len() + 4);
    for (index, c) in name.chars().enumerate() {
        if c.is_uppercase() && index > 0 {
            out.push('_');
        }
        out.push(c.to_ascii_lowercase());
    }
    out
}

fn schema_file_to_stem(file: &str) -> &str {
    file.strip_suffix(".capnp").unwrap_or(file)
}

/// Module name capnp codegen uses for `<stem>.capnp`: `<stem>_capnp`.
fn schema_module_name(file: &str) -> String {
    format!("{}_capnp", schema_file_to_stem(file).replace('-', "_"))
}

fn capnp_version(binary: &str) -> String {
    let output = std::process::Command::new(binary)
        .arg("--version")
        .output()
        .unwrap_or_else(|e| panic!("build.rs: failed to run `{binary} --version`: {e}"));
    if !output.status.success() {
        panic!("build.rs: `{binary} --version` exited {:?}", output.status);
    }
    String::from_utf8_lossy(&output.stdout).trim().to_string()
}
