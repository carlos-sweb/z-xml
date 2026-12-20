//! z-xml: Pure-Zig 0.17 W3C XML 1.0 (Fifth Edition) parser, AST, and serializer.
const std = @import("std");
pub const ast = @import("ast.zig");
pub const limits = @import("limits.zig");
pub const unicode = @import("unicode.zig");
pub const diagnostic = @import("diagnostic.zig");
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
pub const Diagnostic = diagnostic.Diagnostic;
pub const ErrorCode = diagnostic.ErrorCode;

pub const parse = parser.parse;
pub const parseWithDiagnostic = parser.parseWithDiagnostic;
pub const errorToCode = parser.errorToCode;
pub const stringify = serializer.stringify;

pub fn validate(backing_alloc: std.mem.Allocator, raw_input: []const u8) ParseError!void {
    return validateWithDiagnostic(backing_alloc, raw_input, null);
}

pub fn validateWithDiagnostic(
    backing_alloc: std.mem.Allocator,
    raw_input: []const u8,
    diag: ?*Diagnostic,
) ParseError!void {
    var doc = try parseWithDiagnostic(backing_alloc, raw_input, diag);
    doc.deinit();
}

pub const version = "0.1.3";
pub const abi_version: u32 = 1;
