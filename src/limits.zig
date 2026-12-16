//! Safety limits for z-xml (anti Billion Laughs, depth, and memory bounds).
pub const max_input_bytes: usize = 64 * 1024 * 1024;
pub const max_depth: usize = 256;
pub const max_nodes: usize = 1_000_000;
pub const max_entity_expansions: usize = 10_000;
pub const max_entity_depth: usize = 32;
pub const max_expanded_bytes: usize = 16 * 1024 * 1024;
pub const max_indent_spaces: usize = 64;
