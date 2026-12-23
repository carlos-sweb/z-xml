//! Structured error codes and cold-path diagnostic location formatting for z-xml.
//! Zero overhead on the parsing hot path: `computeLineCol` only runs when an error occurs.
const std = @import("std");

/// Stable C-ABI v1 error codes (`0 = OK`, `1..25 = ZXML_ERR_*`).
pub const ErrorCode = enum(u32) {
    ok = 0,
    input_too_large = 1,
    invalid_utf8 = 2,
    invalid_xml_char = 3,
    unexpected_eof = 4,
    unexpected_token = 5,
    invalid_xml_decl = 6,
    invalid_name = 7,
    invalid_comment = 8,
    invalid_pi = 9,
    invalid_cdata = 10,
    invalid_doctype = 11,
    invalid_entity_ref = 12,
    invalid_char_ref = 13,
    duplicate_attribute = 14,
    mismatched_tag = 15,
    illegal_cdata_end_in_text = 16,
    unescaped_less_than_in_attr = 17,
    missing_root_element = 18,
    trailing_content = 19,
    depth_limit_exceeded = 20,
    node_limit_exceeded = 21,
    entity_expansion_limit_exceeded = 22,
    recursive_entity = 23,
    out_of_memory = 24,
    invalid_argument = 25,
};

pub const Location = struct {
    offset: usize = 0,
    line: u32 = 0,
    column: u32 = 0,
};

/// Structured error diagnostic populated only when parsing or validation fails.
/// Note: XML 1.0 §2.11 normalizes `\r\n`/`\r` to `\n` and transcodes UTF-16 to UTF-8
/// before parsing; `line` and `column` match the document lines, while `offset`
/// refers to the 0-based byte offset in the normalized UTF-8 buffer.
pub const Diagnostic = struct {
    code: ErrorCode = .ok,
    offset: usize = 0,
    line: u32 = 0,
    column: u32 = 0,

    pub fn fromInput(code: ErrorCode, input: []const u8, raw_offset: usize) Diagnostic {
        if (code == .ok) return .{};
        if (code == .out_of_memory or code == .invalid_argument) {
            return .{ .code = code };
        }
        const loc = computeLineCol(input, raw_offset);
        return .{
            .code = code,
            .offset = loc.offset,
            .line = loc.line,
            .column = loc.column,
        };
    }
};

pub fn codeFromU32(raw: u32) ?ErrorCode {
    if (raw > @backingInt(ErrorCode.invalid_argument)) return null;
    return @fromBackingInt(raw);
}

pub fn codeName(code: ErrorCode) [:0]const u8 {
    return switch (code) {
        .ok => "OK",
        .input_too_large => "INPUT_TOO_LARGE",
        .invalid_utf8 => "INVALID_UTF8",
        .invalid_xml_char => "INVALID_XML_CHAR",
        .unexpected_eof => "UNEXPECTED_EOF",
        .unexpected_token => "UNEXPECTED_TOKEN",
        .invalid_xml_decl => "INVALID_XML_DECL",
        .invalid_name => "INVALID_NAME",
        .invalid_comment => "INVALID_COMMENT",
        .invalid_pi => "INVALID_PI",
        .invalid_cdata => "INVALID_CDATA",
        .invalid_doctype => "INVALID_DOCTYPE",
        .invalid_entity_ref => "INVALID_ENTITY_REF",
        .invalid_char_ref => "INVALID_CHAR_REF",
        .duplicate_attribute => "DUPLICATE_ATTRIBUTE",
        .mismatched_tag => "MISMATCHED_TAG",
        .illegal_cdata_end_in_text => "ILLEGAL_CDATA_END_IN_TEXT",
        .unescaped_less_than_in_attr => "UNESCAPED_LESS_THAN_IN_ATTR",
        .missing_root_element => "MISSING_ROOT_ELEMENT",
        .trailing_content => "TRAILING_CONTENT",
        .depth_limit_exceeded => "DEPTH_LIMIT_EXCEEDED",
        .node_limit_exceeded => "NODE_LIMIT_EXCEEDED",
        .entity_expansion_limit_exceeded => "ENTITY_EXPANSION_LIMIT_EXCEEDED",
        .recursive_entity => "RECURSIVE_ENTITY",
        .out_of_memory => "OUT_OF_MEMORY",
        .invalid_argument => "INVALID_ARGUMENT",
    };
}

pub fn codeMessage(code: ErrorCode) [:0]const u8 {
    return switch (code) {
        .ok => "",
        .input_too_large => "XML input exceeds maximum allowed size",
        .invalid_utf8 => "invalid UTF-8 / UTF-16 encoding",
        .invalid_xml_char => "illegal XML 1.0 character",
        .unexpected_eof => "unexpected end of XML input",
        .unexpected_token => "unexpected token in XML",
        .invalid_xml_decl => "malformed XML declaration",
        .invalid_name => "invalid XML element or attribute name",
        .invalid_comment => "malformed XML comment (invalid '--' or unclosed)",
        .invalid_pi => "malformed processing instruction",
        .invalid_cdata => "malformed or unclosed CDATA section",
        .invalid_doctype => "malformed DOCTYPE declaration",
        .invalid_entity_ref => "unknown or malformed entity reference",
        .invalid_char_ref => "invalid numeric character reference",
        .duplicate_attribute => "duplicate attribute on element",
        .mismatched_tag => "closing tag does not match opening tag",
        .illegal_cdata_end_in_text => "illegal ']]>' sequence in character data",
        .unescaped_less_than_in_attr => "unescaped '<' inside attribute value",
        .missing_root_element => "XML document has no root element",
        .trailing_content => "unexpected content after root element",
        .depth_limit_exceeded => "maximum XML nesting depth exceeded",
        .node_limit_exceeded => "maximum XML node count exceeded",
        .entity_expansion_limit_exceeded => "XML entity expansion limit exceeded (Billion Laughs protection)",
        .recursive_entity => "recursive XML entity definition",
        .out_of_memory => "out of memory",
        .invalid_argument => "invalid null pointer or document argument",
    };
}

/// Cold-path calculation of 1-based (line, column) for a byte offset.
/// Handles `\n`, `\r\n`, and `\r` line breaks.
pub fn computeLineCol(input: []const u8, raw_offset: usize) Location {
    const off = @min(raw_offset, input.len);
    var line: u32 = 1;
    var col: u32 = 1;
    var i: usize = 0;
    while (i < off) {
        const b = input[i];
        if (b == '\n') {
            line +|= 1;
            col = 1;
            i += 1;
        } else if (b == '\r') {
            line +|= 1;
            col = 1;
            if (i + 1 < off and input[i + 1] == '\n') {
                i += 2;
            } else {
                i += 1;
            }
        } else {
            if ((b & 0xC0) != 0x80) {
                col +|= 1;
            }
            i += 1;
        }
    }
    return .{ .offset = off, .line = line, .column = col };
}

/// Formats a human-readable, NUL-terminated diagnostic message into `buf` without heap allocation.
pub fn formatMessage(buf: []u8, diag: Diagnostic) [:0]const u8 {
    if (buf.len == 0) return "";
    if (diag.code == .ok) {
        buf[0] = 0;
        return buf[0..0 :0];
    }
    const name = codeName(diag.code);
    const reason = codeMessage(diag.code);
    const limit = buf.len - 1;
    const written = if (diag.line > 0)
        std.fmt.bufPrint(buf[0..limit], "XML [{s}] at {d}:{d}: {s}", .{
            name, diag.line, diag.column, reason,
        })
    else
        std.fmt.bufPrint(buf[0..limit], "XML [{s}]: {s}", .{
            name, reason,
        });
    if (written) |s| {
        buf[s.len] = 0;
        return buf[0..s.len :0];
    } else |_| {
        const copy_len = @min(reason.len, limit);
        @memcpy(buf[0..copy_len], reason[0..copy_len]);
        buf[copy_len] = 0;
        return buf[0..copy_len :0];
    }
}
