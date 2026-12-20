//! Exact W3C XML 1.0 Fifth Edition character productions ([2], [3], [4], [4a]),
//! branchless ASCII lookup tables, and SIMD-accelerated UTF-8 / UTF-16 normalization.
const std = @import("std");
const Allocator = std.mem.Allocator;
const diagnostic = @import("diagnostic.zig");

pub const Decoded = struct {
    cp: u21,
    len: u3,
};

pub const ASCII_XML_SPACE_TABLE: [128]bool = blk: {
    var t: [128]bool = @splat(false);
    t[0x20] = true;
    t[0x09] = true;
    t[0x0D] = true;
    t[0x0A] = true;
    break :blk t;
};

pub const ASCII_NAME_START_TABLE: [128]bool = blk: {
    var t: [128]bool = @splat(false);
    for ('A'..'Z' + 1) |c| t[c] = true;
    for ('a'..'z' + 1) |c| t[c] = true;
    t[':'] = true;
    t['_'] = true;
    break :blk t;
};

pub const ASCII_NAME_CHAR_TABLE: [128]bool = blk: {
    var t = ASCII_NAME_START_TABLE;
    for ('0'..'9' + 1) |c| t[c] = true;
    t['-'] = true;
    t['.'] = true;
    break :blk t;
};

pub const ASCII_PUBID_TABLE: [128]bool = blk: {
    var t: [128]bool = @splat(false);
    for ('A'..'Z' + 1) |c| t[c] = true;
    for ('a'..'z' + 1) |c| t[c] = true;
    for ('0'..'9' + 1) |c| t[c] = true;
    for ("\x20\x0D\x0A-'()+,./:=?;!*#@$_%") |c| t[c] = true;
    break :blk t;
};

pub inline fn decodeUtf8(s: []const u8, pos: usize) !Decoded {
    if (pos >= s.len) return error.UnexpectedEof;
    const b0 = s[pos];
    if (b0 < 0x80) return .{ .cp = b0, .len = 1 };
    const n = std.unicode.utf8ByteSequenceLength(b0) catch return error.InvalidUtf8;
    if (pos + n > s.len) return error.InvalidUtf8;
    const cp = std.unicode.utf8Decode(s[pos .. pos + n]) catch return error.InvalidUtf8;
    return .{ .cp = cp, .len = n };
}

/// W3C XML 1.0 [2] Char ::= #x9 | #xA | #xD | [#x20-#xD7FF] | [#xE000-#xFFFD] | [#x10000-#x10FFFF]
pub inline fn isXmlChar(cp: u21) bool {
    return switch (cp) {
        0x09, 0x0A, 0x0D => true,
        0x20...0xD7FF => true,
        0xE000...0xFFFD => true,
        0x10000...0x10FFFF => true,
        else => false,
    };
}

/// W3C XML 1.0 [3] S ::= (#x20 | #x9 | #xD | #xA)+
pub inline fn isXmlSpace(b: u8) bool {
    return b < 128 and ASCII_XML_SPACE_TABLE[b];
}

pub inline fn isAsciiNameStart(b: u8) bool {
    return b < 128 and ASCII_NAME_START_TABLE[b];
}

pub inline fn isAsciiNameChar(b: u8) bool {
    return b < 128 and ASCII_NAME_CHAR_TABLE[b];
}

pub inline fn isPubidChar(b: u8) bool {
    return b < 128 and ASCII_PUBID_TABLE[b];
}

/// W3C XML 1.0 Fifth Edition [4] NameStartChar
pub fn isNameStartChar(cp: u21) bool {
    if (cp < 0x80) return ASCII_NAME_START_TABLE[cp];
    return switch (cp) {
        0xC0...0xD6,
        0xD8...0xF6,
        0xF8...0x2FF,
        0x370...0x37D,
        0x37F...0x1FFF,
        0x200C...0x200D,
        0x2070...0x218F,
        0x2C00...0x2FEF,
        0x3001...0xD7FF,
        0xF900...0xFDCF,
        0xFDF0...0xFFFD,
        0x10000...0xEFFFF,
        => true,
        else => false,
    };
}

/// W3C XML 1.0 Fifth Edition [4a] NameChar
pub fn isNameChar(cp: u21) bool {
    if (cp < 0x80) return ASCII_NAME_CHAR_TABLE[cp];
    if (isNameStartChar(cp)) return true;
    return switch (cp) {
        0xB7,
        0x0300...0x036F,
        0x203F...0x2040,
        => true,
        else => false,
    };
}

/// Decodes input (UTF-8 with optional BOM, or UTF-16 LE/BE with BOM), validates
/// every Unicode scalar is a legal XML 1.0 `Char`, and normalizes `\r\n` and `\r`
/// to `\n` per W3C XML 1.0 §2.11.
/// Temporary UTF-16 transcode buffers are allocated in `scratch`; the returned
/// normalized UTF-8 buffer is always owned by `doc_alloc`.
pub fn normalizeInput(doc_alloc: Allocator, scratch: Allocator, raw: []const u8) ![]u8 {
    return normalizeInputWithLoc(doc_alloc, scratch, raw, null);
}

/// Same as `normalizeInput`, but populates `err_loc` on `InvalidUtf8` / `InvalidXmlChar`
/// with 1-based `(line, column)` and the 0-based byte offset in the normalized UTF-8 stream.
pub fn normalizeInputWithLoc(
    doc_alloc: Allocator,
    scratch: Allocator,
    raw: []const u8,
    err_loc: ?*diagnostic.Location,
) ![]u8 {
    // 1. Detect UTF-16 BOM and transcode to UTF-8 in `scratch` if needed
    var utf8_slice: []const u8 = raw;
    if (raw.len >= 2 and raw[0] == 0xFE and raw[1] == 0xFF) {
        utf8_slice = try decodeUtf16ToUtf8(scratch, raw[2..], .big, err_loc);
    } else if (raw.len >= 2 and raw[0] == 0xFF and raw[1] == 0xFE) {
        utf8_slice = try decodeUtf16ToUtf8(scratch, raw[2..], .little, err_loc);
    } else if (raw.len >= 3 and raw[0] == 0xEF and raw[1] == 0xBB and raw[2] == 0xBF) {
        utf8_slice = raw[3..];
    }

    // 2. SIMD-accelerated validation + lazy chunked `\r\n` / `\r` -> `\n` normalization.
    // If no `\r` is encountered, we validate in place and do a single `doc_alloc.dupe`.
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(doc_alloc);
    var has_cr = false;
    var chunk_start: usize = 0;

    const v_ascii_limit: @Vector(16, u8) = @splat(0x80);
    const v_space: @Vector(16, u8) = @splat(0x20);
    const v_tab: @Vector(16, u8) = @splat('\t');
    const v_lf: @Vector(16, u8) = @splat('\n');
    const v_false: @Vector(16, bool) = @splat(false);
    const v_true: @Vector(16, bool) = @splat(true);

    var i: usize = 0;
    while (i + 16 <= utf8_slice.len) {
        const v: @Vector(16, u8) = utf8_slice[i..][0..16].*;
        const is_clean_ascii = @select(bool, v < v_ascii_limit, v >= v_space, v_false);
        const is_ascii_or_tab = @select(bool, is_clean_ascii, v_true, v == v_tab);
        const is_clean = @select(bool, is_ascii_or_tab, v_true, v == v_lf);
        if (@reduce(.And, is_clean)) {
            i += 16;
            continue;
        }
        // Fallback: process the full 16-byte window in scalar to avoid re-scanning
        const chunk_end = i + 16;
        while (i < chunk_end and i < utf8_slice.len) {
            stepScalar(doc_alloc, utf8_slice, &i, &out, &has_cr, &chunk_start) catch |err| {
                if (err_loc) |loc| {
                    var computed = diagnostic.computeLineCol(utf8_slice, i);
                    if (has_cr) {
                        computed.offset = out.items.len + (i - chunk_start);
                    }
                    loc.* = computed;
                }
                return err;
            };
        }
    }

    while (i < utf8_slice.len) {
        stepScalar(doc_alloc, utf8_slice, &i, &out, &has_cr, &chunk_start) catch |err| {
            if (err_loc) |loc| {
                var computed = diagnostic.computeLineCol(utf8_slice, i);
                if (has_cr) {
                    computed.offset = out.items.len + (i - chunk_start);
                }
                loc.* = computed;
            }
            return err;
        };
    }

    if (!has_cr) {
        return try doc_alloc.dupe(u8, utf8_slice);
    }
    if (chunk_start < utf8_slice.len) {
        try out.appendSlice(doc_alloc, utf8_slice[chunk_start..]);
    }
    return try out.toOwnedSlice(doc_alloc);
}

inline fn stepScalar(
    doc_alloc: Allocator,
    utf8_slice: []const u8,
    i: *usize,
    out: *std.ArrayListUnmanaged(u8),
    has_cr: *bool,
    chunk_start: *usize,
) !void {
    const b = utf8_slice[i.*];
    if (b == '\r') {
        if (!has_cr.*) {
            has_cr.* = true;
            try out.ensureTotalCapacity(doc_alloc, utf8_slice.len);
        }
        if (i.* > chunk_start.*) {
            try out.appendSlice(doc_alloc, utf8_slice[chunk_start.*..i.*]);
        }
        try out.append(doc_alloc, '\n');
        i.* += 1;
        if (i.* < utf8_slice.len and utf8_slice[i.*] == '\n') i.* += 1;
        chunk_start.* = i.*;
        return;
    }
    if (b < 0x80) {
        if (!isXmlChar(b)) return error.InvalidXmlChar;
        i.* += 1;
        return;
    }
    const d = try decodeUtf8(utf8_slice, i.*);
    if (!isXmlChar(d.cp)) return error.InvalidXmlChar;
    i.* += d.len;
}

fn decodeUtf16ToUtf8(
    alloc: Allocator,
    bytes: []const u8,
    endian: std.builtin.Endian,
    err_loc: ?*diagnostic.Location,
) ![]u8 {
    if (bytes.len % 2 != 0) {
        if (err_loc) |loc| loc.* = .{ .offset = 0, .line = 1, .column = 1 };
        return error.InvalidUtf8;
    }
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(alloc);
    try out.ensureTotalCapacity(alloc, bytes.len / 2);

    var i: usize = 0;
    while (i < bytes.len) {
        const w0: u16 = if (endian == .big)
            (@as(u16, bytes[i]) << 8) | bytes[i + 1]
        else
            (@as(u16, bytes[i + 1]) << 8) | bytes[i];
        i += 2;

        var cp: u21 = undefined;
        if (w0 >= 0xD800 and w0 <= 0xDBFF) {
            if (i + 2 > bytes.len) {
                if (err_loc) |loc| loc.* = diagnostic.computeLineCol(out.items, out.items.len);
                return error.InvalidUtf8;
            }
            const w1: u16 = if (endian == .big)
                (@as(u16, bytes[i]) << 8) | bytes[i + 1]
            else
                (@as(u16, bytes[i + 1]) << 8) | bytes[i];
            i += 2;
            if (w1 < 0xDC00 or w1 > 0xDFFF) {
                if (err_loc) |loc| loc.* = diagnostic.computeLineCol(out.items, out.items.len);
                return error.InvalidUtf8;
            }
            cp = 0x10000 + ((@as(u21, w0 - 0xD800) << 10) | @as(u21, w1 - 0xDC00));
        } else if (w0 >= 0xDC00 and w0 <= 0xDFFF) {
            if (err_loc) |loc| loc.* = diagnostic.computeLineCol(out.items, out.items.len);
            return error.InvalidUtf8;
        } else {
            cp = w0;
        }

        if (!isXmlChar(cp)) {
            if (err_loc) |loc| loc.* = diagnostic.computeLineCol(out.items, out.items.len);
            return error.InvalidXmlChar;
        }
        var buf: [4]u8 = undefined;
        const n = std.unicode.utf8Encode(cp, &buf) catch {
            if (err_loc) |loc| loc.* = diagnostic.computeLineCol(out.items, out.items.len);
            return error.InvalidUtf8;
        };
        try out.appendSlice(alloc, buf[0..n]);
    }
    return try out.toOwnedSlice(alloc);
}
