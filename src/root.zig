//! z-xml: Pure-Zig 0.17 W3C XML 1.0 (Fifth Edition) parser, AST, and serializer.
pub const ast = @import("ast.zig");
pub const limits = @import("limits.zig");
pub const unicode = @import("unicode.zig");
pub const parser = @import("parser.zig");
pub const serializer = @import("serializer.zig");

pub const Document = ast.Document;
pub const Node = ast.Node;
pub const NodeKind = ast.NodeKind;
pub const Attribute = ast.Attribute;
pub const XmlDecl = ast.XmlDecl;
pub const ParseError = parser.ParseError;
pub const StringifyError = serializer.StringifyError;
pub const StringifyOptions = serializer.StringifyOptions;

pub const parse = parser.parse;
pub const stringify = serializer.stringify;

pub const version = "0.1.2";
pub const abi_version: u32 = 1;
