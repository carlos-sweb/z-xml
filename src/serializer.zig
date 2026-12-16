//! Well-formed W3C XML 1.0 serializer with depth/overflow protection and chunked escaping.
const std = @import("std");
const Allocator = std.mem.Allocator;
const ast = @import("ast.zig");
const limits = @import("limits.zig");

pub const StringifyError = error{
    DepthLimitExceeded,
    OutOfMemory,
};

pub const StringifyOptions = struct {
    indent_spaces: usize = 0,
    include_declaration: bool = false,
};

pub fn stringify(alloc: Allocator, doc: *const ast.Document, opts: StringifyOptions) StringifyError![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(alloc);

    const indent = @min(opts.indent_spaces, limits.max_indent_spaces);
    const est = std.math.mul(usize, doc.node_count, 24) catch 4096;
    try out.ensureTotalCapacity(alloc, @max(@as(usize, 64), @min(est, 1024 * 1024)));

    if (opts.include_declaration or doc.decl != null) {
        const d = doc.decl orelse ast.XmlDecl{};
        try out.appendSlice(alloc, "<?xml version=\"");
        try out.appendSlice(alloc, d.version);
        try out.append(alloc, '"');
        if (d.encoding) |enc| {
            try out.appendSlice(alloc, " encoding=\"");
            try out.appendSlice(alloc, enc);
            try out.append(alloc, '"');
        }
        if (d.standalone) |sa| {
            try out.appendSlice(alloc, if (sa) " standalone=\"yes\"" else " standalone=\"no\"");
        }
        try out.appendSlice(alloc, "?>");
        if (indent > 0) try out.append(alloc, '\n');
    }

    if (doc.root) |root| {
        try writeNode(alloc, &out, root, 0, indent);
    }
    return try out.toOwnedSlice(alloc);
}

fn writeNode(
    alloc: Allocator,
    out: *std.ArrayListUnmanaged(u8),
    node: *const ast.Node,
    depth: usize,
    indent_spaces: usize,
) StringifyError!void {
    if (depth > limits.max_depth) return error.DepthLimitExceeded;
    switch (node.kind) {
        .element => {
            if (indent_spaces > 0 and depth > 0) {
                const pad = std.math.mul(usize, depth, indent_spaces) catch return error.OutOfMemory;
                try out.appendNTimes(alloc, ' ', pad);
            }
            try out.append(alloc, '<');
            try out.appendSlice(alloc, node.name);
            for (node.attrs.items) |a| {
                try out.append(alloc, ' ');
                try out.appendSlice(alloc, a.name);
                try out.appendSlice(alloc, "=\"");
                try escapeAttr(alloc, out, a.value);
                try out.append(alloc, '"');
            }
            if (node.children.items.len == 0) {
                try out.appendSlice(alloc, "/>");
                if (indent_spaces > 0) try out.append(alloc, '\n');
                return;
            }
            try out.append(alloc, '>');
            const has_elem_child = blk: {
                for (node.children.items) |ch| {
                    if (ch.kind == .element) break :blk true;
                }
                break :blk false;
            };
            if (indent_spaces > 0 and has_elem_child) try out.append(alloc, '\n');
            for (node.children.items) |ch| {
                try writeNode(alloc, out, ch, depth + 1, indent_spaces);
            }
            if (indent_spaces > 0 and has_elem_child) {
                const pad = std.math.mul(usize, depth, indent_spaces) catch return error.OutOfMemory;
                try out.appendNTimes(alloc, ' ', pad);
            }
            try out.appendSlice(alloc, "</");
            try out.appendSlice(alloc, node.name);
            try out.append(alloc, '>');
            if (indent_spaces > 0) try out.append(alloc, '\n');
        },
        .text => try escapeText(alloc, out, node.data),
        .cdata => {
            try out.appendSlice(alloc, "<![CDATA[");
            try out.appendSlice(alloc, node.data);
            try out.appendSlice(alloc, "]]>");
        },
        .comment => {
            try out.appendSlice(alloc, "<!--");
            try out.appendSlice(alloc, node.data);
            try out.appendSlice(alloc, "-->");
        },
        .processing_instruction => {
            try out.appendSlice(alloc, "<?");
            try out.appendSlice(alloc, node.name);
            if (node.data.len > 0) {
                try out.append(alloc, ' ');
                try out.appendSlice(alloc, node.data);
            }
            try out.appendSlice(alloc, "?>");
        },
    }
}

fn escapeText(alloc: Allocator, out: *std.ArrayListUnmanaged(u8), s: []const u8) Allocator.Error!void {
    var chunk_start: usize = 0;
    for (s, 0..) |c, i| {
        const repl: ?[]const u8 = switch (c) {
            '&' => "&amp;",
            '<' => "&lt;",
            '>' => "&gt;",
            else => null,
        };
        if (repl) |r| {
            if (i > chunk_start) try out.appendSlice(alloc, s[chunk_start..i]);
            try out.appendSlice(alloc, r);
            chunk_start = i + 1;
        }
    }
    if (chunk_start < s.len) try out.appendSlice(alloc, s[chunk_start..]);
}

fn escapeAttr(alloc: Allocator, out: *std.ArrayListUnmanaged(u8), s: []const u8) Allocator.Error!void {
    var chunk_start: usize = 0;
    for (s, 0..) |c, i| {
        const repl: ?[]const u8 = switch (c) {
            '&' => "&amp;",
            '<' => "&lt;",
            '>' => "&gt;",
            '"' => "&quot;",
            '\t' => "&#x9;",
            '\n' => "&#xA;",
            '\r' => "&#xD;",
            else => null,
        };
        if (repl) |r| {
            if (i > chunk_start) try out.appendSlice(alloc, s[chunk_start..i]);
            try out.appendSlice(alloc, r);
            chunk_start = i + 1;
        }
    }
    if (chunk_start < s.len) try out.appendSlice(alloc, s[chunk_start..]);
}
