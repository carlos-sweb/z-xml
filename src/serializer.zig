//! Well-formed W3C XML 1.0 serializer with optional indentation.
const std = @import("std");
const Allocator = std.mem.Allocator;
const ast = @import("ast.zig");

pub const StringifyOptions = struct {
    indent_spaces: usize = 0,
    include_declaration: bool = false,
};

pub fn stringify(alloc: Allocator, doc: *const ast.Document, opts: StringifyOptions) ![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(alloc);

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
        if (opts.indent_spaces > 0) try out.append(alloc, '\n');
    }

    if (doc.root) |root| {
        try writeNode(alloc, &out, root, 0, opts);
    }
    return try out.toOwnedSlice(alloc);
}

fn writeNode(
    alloc: Allocator,
    out: *std.ArrayListUnmanaged(u8),
    node: *const ast.Node,
    depth: usize,
    opts: StringifyOptions,
) Allocator.Error!void {
    switch (node.kind) {
        .element => {
            if (opts.indent_spaces > 0 and depth > 0) {
                try out.appendNTimes(alloc, ' ', depth * opts.indent_spaces);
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
                if (opts.indent_spaces > 0) try out.append(alloc, '\n');
                return;
            }
            try out.append(alloc, '>');
            const has_elem_child = blk: {
                for (node.children.items) |ch| {
                    if (ch.kind == .element) break :blk true;
                }
                break :blk false;
            };
            if (opts.indent_spaces > 0 and has_elem_child) try out.append(alloc, '\n');
            for (node.children.items) |ch| {
                try writeNode(alloc, out, ch, depth + 1, opts);
            }
            if (opts.indent_spaces > 0 and has_elem_child) {
                try out.appendNTimes(alloc, ' ', depth * opts.indent_spaces);
            }
            try out.appendSlice(alloc, "</");
            try out.appendSlice(alloc, node.name);
            try out.append(alloc, '>');
            if (opts.indent_spaces > 0) try out.append(alloc, '\n');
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

fn escapeText(alloc: Allocator, out: *std.ArrayListUnmanaged(u8), s: []const u8) !void {
    for (s) |c| {
        switch (c) {
            '&' => try out.appendSlice(alloc, "&amp;"),
            '<' => try out.appendSlice(alloc, "&lt;"),
            '>' => try out.appendSlice(alloc, "&gt;"),
            else => try out.append(alloc, c),
        }
    }
}

fn escapeAttr(alloc: Allocator, out: *std.ArrayListUnmanaged(u8), s: []const u8) !void {
    for (s) |c| {
        switch (c) {
            '&' => try out.appendSlice(alloc, "&amp;"),
            '<' => try out.appendSlice(alloc, "&lt;"),
            '>' => try out.appendSlice(alloc, "&gt;"),
            '"' => try out.appendSlice(alloc, "&quot;"),
            '\t' => try out.appendSlice(alloc, "&#x9;"),
            '\n' => try out.appendSlice(alloc, "&#xA;"),
            '\r' => try out.appendSlice(alloc, "&#xD;"),
            else => try out.append(alloc, c),
        }
    }
}
