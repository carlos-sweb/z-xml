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

pub const ZXmlErrorInfo = extern struct {
    code: u32,
    name: [*:0]const u8,
    message: [*:0]const u8,
    offset: usize,
    line: u32,
    column: u32,
};

const LastError = struct {
    diag: zxml.Diagnostic = .{},
    msg_buf: [256]u8 = @splat(0),

    fn clear(self: *LastError) void {
        self.diag = .{};
        self.msg_buf[0] = 0;
    }

    fn set(self: *LastError, diag: zxml.Diagnostic) void {
        self.diag = diag;
        _ = zxml.diagnostic.formatMessage(&self.msg_buf, diag);
    }

    fn setCode(self: *LastError, code: zxml.ErrorCode) void {
        self.set(.{ .code = code });
    }

    fn messagePtr(self: *const LastError) [*:0]const u8 {
        return @ptrCast(&self.msg_buf);
    }
};

threadlocal var last_err: LastError = .{};

fn toStr(s: []const u8) ZXmlStr {
    return if (s.len == 0) empty_str else .{ .ptr = s.ptr, .len = s.len };
}

pub export fn zxml_abi_version() callconv(.c) u32 {
    return zxml.abi_version;
}

pub export fn zxml_version() callconv(.c) [*:0]const u8 {
    return zxml.version;
}

pub export fn zxml_last_error_code() callconv(.c) u32 {
    return @backingInt(last_err.diag.code);
}

pub export fn zxml_error_name(code: u32) callconv(.c) [*:0]const u8 {
    const ec = zxml.diagnostic.codeFromU32(code) orelse return "";
    return zxml.diagnostic.codeName(ec).ptr;
}

pub export fn zxml_last_error_message() callconv(.c) [*:0]const u8 {
    if (last_err.diag.code == .ok) return "";
    return last_err.messagePtr();
}

pub export fn zxml_last_error_info(out: ?*ZXmlErrorInfo) callconv(.c) bool {
    const dst = out orelse return false;
    if (last_err.diag.code == .ok) return false;
    dst.* = .{
        .code = @backingInt(last_err.diag.code),
        .name = zxml.diagnostic.codeName(last_err.diag.code).ptr,
        .message = last_err.messagePtr(),
        .offset = last_err.diag.offset,
        .line = last_err.diag.line,
        .column = last_err.diag.column,
    };
    return true;
}

pub export fn zxml_validate(input: ?[*]const u8, input_len: usize) callconv(.c) bool {
    last_err.clear();
    if (input == null and input_len > 0) {
        last_err.setCode(.invalid_argument);
        return false;
    }
    const slice: []const u8 = if (input) |p| p[0..input_len] else "";
    var diag: zxml.Diagnostic = .{};
    zxml.validateWithDiagnostic(alloc, slice, &diag) catch {
        last_err.set(diag);
        return false;
    };
    return true;
}

pub export fn zxml_parse(input: ?[*]const u8, input_len: usize) callconv(.c) ?*zxml.Document {
    last_err.clear();
    if (input == null and input_len > 0) {
        last_err.setCode(.invalid_argument);
        return null;
    }
    const slice: []const u8 = if (input) |p| p[0..input_len] else "";
    const doc_ptr = alloc.create(zxml.Document) catch {
        last_err.setCode(.out_of_memory);
        return null;
    };
    var diag: zxml.Diagnostic = .{};
    doc_ptr.* = zxml.parseWithDiagnostic(alloc, slice, &diag) catch {
        alloc.destroy(doc_ptr);
        last_err.set(diag);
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
    last_err.clear();
    const d = doc orelse {
        last_err.setCode(.invalid_argument);
        return null_str;
    };
    const clamped = @min(indent_spaces, zxml.limits.max_indent_spaces);
    const s = zxml.stringify(alloc, d, .{
        .indent_spaces = clamped,
        .include_declaration = include_decl,
    }) catch |err| {
        last_err.setCode(switch (err) {
            error.DepthLimitExceeded => .depth_limit_exceeded,
            error.OutOfMemory => .out_of_memory,
        });
        return null_str;
    };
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

test "zxml_stringify maps DepthLimitExceeded to ZXML_ERR_DEPTH_LIMIT_EXCEEDED" {
    const t_alloc = std.testing.allocator;
    var doc = zxml.Document.init(t_alloc);
    defer doc.deinit();
    const da = doc.allocator();

    // Create depth = max_depth + 2 so writeNode hits `depth > limits.max_depth`
    var cur = try da.create(zxml.Node);
    cur.* = .{ .kind = .element, .name = "n" };
    doc.root = cur;
    for (0..zxml.limits.max_depth + 1) |_| {
        const child = try da.create(zxml.Node);
        child.* = .{ .kind = .element, .name = "n" };
        try cur.children.append(da, child);
        cur = child;
    }

    const res = zxml_stringify(&doc, 0, false);
    try std.testing.expect(res.ptr == null and res.len == 0);
    try std.testing.expectEqual(@backingInt(zxml.ErrorCode.depth_limit_exceeded), zxml_last_error_code());
    try std.testing.expectEqual(@as(u32, 20), zxml_last_error_code());
}
