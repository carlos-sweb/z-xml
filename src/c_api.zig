//! Zero-libc C-ABI v1 for libzxml (hardened FFI boundary).
const std = @import("std");
const zxml = @import("root.zig");

const alloc = std.heap.smp_allocator;
const INVALID_KIND: u32 = std.math.maxInt(u32);

pub const ZXmlStr = extern struct {
    ptr: ?[*]const u8,
    len: usize,
};

const empty_str: ZXmlStr = .{ .ptr = "", .len = 0 };
const null_str: ZXmlStr = .{ .ptr = null, .len = 0 };

fn toStr(s: []const u8) ZXmlStr {
    return if (s.len == 0) empty_str else .{ .ptr = s.ptr, .len = s.len };
}

pub export fn zxml_abi_version() callconv(.c) u32 {
    return zxml.abi_version;
}

pub export fn zxml_version() callconv(.c) [*:0]const u8 {
    return zxml.version;
}

pub export fn zxml_parse(input: ?[*]const u8, input_len: usize) callconv(.c) ?*zxml.Document {
    if (input == null and input_len > 0) return null;
    const slice: []const u8 = if (input) |p| p[0..input_len] else "";
    const doc_ptr = alloc.create(zxml.Document) catch return null;
    doc_ptr.* = zxml.parse(alloc, slice) catch {
        alloc.destroy(doc_ptr);
        return null;
    };
    return doc_ptr;
}

pub export fn zxml_free(doc: ?*zxml.Document) callconv(.c) void {
    const d = doc orelse return;
    d.deinit();
    alloc.destroy(d);
}

pub export fn zxml_stringify(doc: ?*const zxml.Document, indent_spaces: usize, include_decl: bool) callconv(.c) ZXmlStr {
    const d = doc orelse return null_str;
    const clamped = @min(indent_spaces, zxml.limits.max_indent_spaces);
    const s = zxml.stringify(alloc, d, .{
        .indent_spaces = clamped,
        .include_declaration = include_decl,
    }) catch return null_str;
    return if (s.len == 0) empty_str else .{ .ptr = s.ptr, .len = s.len };
}

pub export fn zxml_string_free(s: ZXmlStr) callconv(.c) void {
    const p = s.ptr orelse return;
    if (s.len == 0) return;
    alloc.free(p[0..s.len]);
}

pub export fn zxml_doc_root(doc: ?*const zxml.Document) callconv(.c) ?*const zxml.Node {
    const d = doc orelse return null;
    return d.root;
}

pub export fn zxml_node_kind(node: ?*const zxml.Node) callconv(.c) u32 {
    const n = node orelse return INVALID_KIND;
    return @backingInt(n.kind);
}

pub export fn zxml_node_name(node: ?*const zxml.Node) callconv(.c) ZXmlStr {
    const n = node orelse return null_str;
    return toStr(n.name);
}

pub export fn zxml_node_data(node: ?*const zxml.Node) callconv(.c) ZXmlStr {
    const n = node orelse return null_str;
    return toStr(n.data);
}

pub export fn zxml_node_attr_count(node: ?*const zxml.Node) callconv(.c) usize {
    const n = node orelse return 0;
    return n.attrs.items.len;
}

pub export fn zxml_node_attr_name(node: ?*const zxml.Node, index: usize) callconv(.c) ZXmlStr {
    const n = node orelse return null_str;
    if (index >= n.attrs.items.len) return null_str;
    return toStr(n.attrs.items[index].name);
}

pub export fn zxml_node_attr_value(node: ?*const zxml.Node, index: usize) callconv(.c) ZXmlStr {
    const n = node orelse return null_str;
    if (index >= n.attrs.items.len) return null_str;
    return toStr(n.attrs.items[index].value);
}

pub export fn zxml_node_attr_get(
    node: ?*const zxml.Node,
    name: ?[*]const u8,
    name_len: usize,
) callconv(.c) ZXmlStr {
    const n = node orelse return null_str;
    if (name == null and name_len > 0) return null_str;
    const key: []const u8 = if (name) |p| p[0..name_len] else "";
    const val = n.getAttr(key) orelse return null_str;
    return toStr(val);
}

pub export fn zxml_node_child_count(node: ?*const zxml.Node) callconv(.c) usize {
    const n = node orelse return 0;
    return n.children.items.len;
}

pub export fn zxml_node_child_at(node: ?*const zxml.Node, index: usize) callconv(.c) ?*const zxml.Node {
    const n = node orelse return null;
    if (index >= n.children.items.len) return null;
    return n.children.items[index];
}
