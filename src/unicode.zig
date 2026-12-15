//! Exact W3C XML 1.0 Fifth Edition character productions ([2], [3], [4], [4a])
//! and UTF-8 / UTF-16 (LE/BE with BOM) normalization.
const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Decoded = struct {
    cp: u21,
    len: u3,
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
    return b == 0x20 or b == 0x09 or b == 0x0D or b == 0x0A;
}

/// W3C XML 1.0 Fifth Edition [4] NameStartChar
pub fn isNameStartChar(cp: u21) bool {
    if (cp < 0x80) {
        return (cp >= 'A' and cp <= 'Z') or (cp >= 'a' and cp <= 'z') or cp == ':' or cp == '_';
    }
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
    if (cp < 0x80) {
        return (cp >= 'A' and cp <= 'Z') or
            (cp >= 'a' and cp <= 'z') or
            (cp >= '0' and cp <= '9') or
            cp == ':' or cp == '_' or cp == '-' or cp == '.';
    }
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
pub fn normalizeInput(alloc: Allocator, raw: []const u8) ![]u8 {
    // 1. Detect UTF-16 BOM and transcode to UTF-8 if needed
    var utf8_slice: []const u8 = raw;
    var temp_utf8: ?[]u8 = null;
    defer if (temp_utf8) |t| alloc.free(t);

    if (raw.len >= 2 and raw[0] == 0xFE and raw[1] == 0xFF) {
        temp_utf8 = try decodeUtf16ToUtf8(alloc, raw[2..], .big);
        utf8_slice = temp_utf8.?;
    } else if (raw.len >= 2 and raw[0] == 0xFF and raw[1] == 0xFE) {
        temp_utf8 = try decodeUtf16ToUtf8(alloc, raw[2..], .little);
        utf8_slice = temp_utf8.?;
    } else if (raw.len >= 3 and raw[0] == 0xEF and raw[1] == 0xBB and raw[2] == 0xBF) {
        utf8_slice = raw[3..];
    }

    // 2. Validate UTF-8 + XML 1.0 Char + normalize \r\n / \r -> \n
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(alloc);
    try out.ensureTotalCapacity(alloc, utf8_slice.len);

    var i: usize = 0;
    while (i < utf8_slice.len) {
        const b = utf8_slice[i];
        if (b == '\r') {
            try out.append(alloc, '\n');
            i += 1;
            if (i < utf8_slice.len and utf8_slice[i] == '\n') i += 1;
            continue;
        }
        if (b < 0x80) {
            if (!isXmlChar(b)) return error.InvalidXmlChar;
            try out.append(alloc, b);
            i += 1;
            continue;
        }
        const d = try decodeUtf8(utf8_slice, i);
        if (!isXmlChar(d.cp)) return error.InvalidXmlChar;
        try out.appendSlice(alloc, utf8_slice[i .. i + d.len]);
        i += d.len;
    }

    return try out.toOwnedSlice(alloc);
}

fn decodeUtf16ToUtf8(alloc: Allocator, bytes: []const u8, endian: std.builtin.Endian) ![]u8 {
    if (bytes.len % 2 != 0) return error.InvalidUtf8;
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(alloc);

    var i: usize = 0;
    while (i < bytes.len) {
        const w0: u16 = if (endian == .big)
            (@as(u16, bytes[i]) << 8) | bytes[i + 1]
        else
            (@as(u16, bytes[i + 1]) << 8) | bytes[i];
        i += 2;

        var cp: u21 = undefined;
        if (w0 >= 0xD800 and w0 <= 0xDBFF) {
            if (i + 2 > bytes.len) return error.InvalidUtf8;
            const w1: u16 = if (endian == .big)
                (@as(u16, bytes[i]) << 8) | bytes[i + 1]
            else
                (@as(u16, bytes[i + 1]) << 8) | bytes[i];
            i += 2;
            if (w1 < 0xDC00 or w1 > 0xDFFF) return error.InvalidUtf8;
            cp = 0x10000 + ((@as(u21, w0 - 0xD800) << 10) | @as(u21, w1 - 0xDC00));
        } else if (w0 >= 0xDC00 and w0 <= 0xDFFF) {
            return error.InvalidUtf8;
        } else {
            cp = w0;
        }

        if (!isXmlChar(cp)) return error.InvalidXmlChar;
        var buf: [4]u8 = undefined;
        const n = std.unicode.utf8Encode(cp, &buf) catch return error.InvalidUtf8;
        try out.appendSlice(alloc, buf[0..n]);
    }
    return try out.toOwnedSlice(alloc);
}
