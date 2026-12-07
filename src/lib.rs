#![cfg_attr(not(feature = "std"), no_std)]

extern crate alloc;

include!(concat!(env!("OUT_DIR"), "/schema_modules.rs"));
include!(concat!(env!("OUT_DIR"), "/contract.rs"));

pub use schema::*;
pub use contract::*;
