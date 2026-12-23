//! Strict W3C XML 1.0 (Fifth Edition) non-validating well-formedness parser.
//! Supports XMLDecl, internal DTD subset (with entity expansion & Billion Laughs
//! protection), attribute normalization (§3.3.3), CDATA, comments, PIs, and UTF-8/UTF-16.
const std = @import("std");
const Allocator = std.mem.Allocator;
const ast = @import("ast.zig");
const limits = @import("limits.zig");
const uni = @import("unicode.zig");
const diagnostic = @import("diagnostic.zig");

pub const ParseError = error{
    InputTooLarge,
    InvalidUtf8,
    InvalidXmlChar,
    UnexpectedEof,
    UnexpectedToken,
    InvalidXmlDecl,
    InvalidName,
    InvalidComment,
    InvalidPI,
    InvalidCdata,
    InvalidDoctype,
    InvalidEntityRef,
    InvalidCharRef,
    DuplicateAttribute,
    MismatchedTag,
    IllegalCdataEndInText,
    UnescapedLessThanInAttr,
    MissingRootElement,
    TrailingContent,
    DepthLimitExceeded,
    NodeLimitExceeded,
    EntityExpansionLimitExceeded,
    RecursiveEntity,
    OutOfMemory,
};

const EntityDef = struct {
    value: []const u8,
    is_external: bool = false,
    is_unparsed: bool = false,
};

pub fn errorToCode(err: ParseError) diagnostic.ErrorCode {
    return switch (err) {
        error.InputTooLarge => .input_too_large,
        error.InvalidUtf8 => .invalid_utf8,
        error.InvalidXmlChar => .invalid_xml_char,
        error.UnexpectedEof => .unexpected_eof,
        error.UnexpectedToken => .unexpected_token,
        error.InvalidXmlDecl => .invalid_xml_decl,
        error.InvalidName => .invalid_name,
        error.InvalidComment => .invalid_comment,
        error.InvalidPI => .invalid_pi,
        error.InvalidCdata => .invalid_cdata,
        error.InvalidDoctype => .invalid_doctype,
        error.InvalidEntityRef => .invalid_entity_ref,
        error.InvalidCharRef => .invalid_char_ref,
        error.DuplicateAttribute => .duplicate_attribute,
        error.MismatchedTag => .mismatched_tag,
        error.IllegalCdataEndInText => .illegal_cdata_end_in_text,
        error.UnescapedLessThanInAttr => .unescaped_less_than_in_attr,
        error.MissingRootElement => .missing_root_element,
        error.TrailingContent => .trailing_content,
        error.DepthLimitExceeded => .depth_limit_exceeded,
        error.NodeLimitExceeded => .node_limit_exceeded,
        error.EntityExpansionLimitExceeded => .entity_expansion_limit_exceeded,
        error.RecursiveEntity => .recursive_entity,
        error.OutOfMemory => .out_of_memory,
    };
}

pub fn parse(backing_alloc: Allocator, raw_input: []const u8) ParseError!ast.Document {
    return parseWithDiagnostic(backing_alloc, raw_input, null);
}

pub fn parseWithDiagnostic(
    backing_alloc: Allocator,
    raw_input: []const u8,
    diag: ?*diagnostic.Diagnostic,
) ParseError!ast.Document {
    if (diag) |d| d.* = .{};
    if (raw_input.len > limits.max_input_bytes) {
        if (diag) |d| d.* = .{ .code = .input_too_large, .offset = limits.max_input_bytes };
        return error.InputTooLarge;
    }
    var doc = ast.Document.init(backing_alloc);
    errdefer doc.deinit();

    var scratch_arena = std.heap.ArenaAllocator.init(backing_alloc);
    defer scratch_arena.deinit();
    const scratch = scratch_arena.allocator();

    const alloc = doc.allocator();
    var norm_loc: diagnostic.Location = .{};
    const input = uni.normalizeInputWithLoc(
        alloc,
        scratch,
        raw_input,
        if (diag != null) &norm_loc else null,
    ) catch |err| {
        const mapped: ParseError = switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.InvalidXmlChar => error.InvalidXmlChar,
            else => error.InvalidUtf8,
        };
        if (diag) |d| {
            const code = errorToCode(mapped);
            d.* = if (code == .out_of_memory)
                .{ .code = code }
            else
                .{
                    .code = code,
                    .offset = norm_loc.offset,
                    .line = norm_loc.line,
                    .column = norm_loc.column,
                };
        }
        return mapped;
    };

    var p = Parser{
        .alloc = alloc,
        .scratch = scratch,
        .doc = &doc,
        .input = input,
        .pos = 0,
    };

    p.parseDocument() catch |err| {
        if (diag) |d| {
            d.* = diagnostic.Diagnostic.fromInput(errorToCode(err), input, p.pos);
        }
        return err;
    };
    doc.node_count = p.node_count;
    return doc;
}

const Parser = struct {
    alloc: Allocator,
    scratch: Allocator,
    doc: *ast.Document,
    input: []const u8,
    pos: usize,
    depth: usize = 0,
    node_count: usize = 0,

    // DTD entity table (general entities) + anti-Billion-Laughs counters
    entities: std.StringHashMapUnmanaged(EntityDef) = .empty,
    has_external_dtd: bool = false,
    standalone_yes: bool = false,
    entity_expansions: usize = 0,
    expanded_bytes: usize = 0,
    entity_stack: std.ArrayListUnmanaged([]const u8) = .empty,

    inline fn atEof(self: *const Parser) bool {
        return self.pos >= self.input.len;
    }

    inline fn peek(self: *const Parser) ?u8 {
        return if (self.pos < self.input.len) self.input[self.pos] else null;
    }

    inline fn startsWith(self: *const Parser, prefix: []const u8) bool {
        return std.mem.startsWith(u8, self.input[self.pos..], prefix);
    }

    fn skipS(self: *Parser) bool {
        const start = self.pos;
        while (self.pos < self.input.len and uni.isXmlSpace(self.input[self.pos])) : (self.pos += 1) {}
        return self.pos > start;
    }

    fn parseDocument(self: *Parser) ParseError!void {
        // Optional XMLDecl at very start of document (byte 0, no preceding whitespace)
        if (self.startsWith("<?xml") and
            (self.pos + 5 >= self.input.len or uni.isXmlSpace(self.input[self.pos + 5]) or self.input[self.pos + 5] == '?'))
        {
            self.doc.decl = try self.parseXmlDecl();
            if (self.doc.decl.?.standalone) |sa| {
                self.standalone_yes = sa;
            }
        }

        // Misc* before DOCTYPE
        try self.parseMisc(&self.doc.prolog_misc);

        // Optional DOCTYPE
        if (self.startsWith("<!DOCTYPE")) {
            try self.parseDoctype();
            try self.parseMisc(&self.doc.prolog_misc);
        }

        // Required single root element
        if (self.atEof() or self.peek() != '<') return error.MissingRootElement;
        self.doc.root = try self.parseElement();

        // Epilog Misc*
        try self.parseMisc(&self.doc.epilog_misc);

        if (!self.atEof()) return error.TrailingContent;
    }

    fn parseXmlDecl(self: *Parser) ParseError!ast.XmlDecl {
        self.pos += 5; // consume "<?xml"
        if (!self.skipS()) return error.InvalidXmlDecl;

        // Required `version = ('1.' [0-9]+)`
        if (!self.startsWith("version")) return error.InvalidXmlDecl;
        self.pos += 7;
        _ = self.skipS();
        if (self.peek() != '=') return error.InvalidXmlDecl;
        self.pos += 1;
        _ = self.skipS();
        const ver = try self.parseQuotedLiteral();
        if (ver.len < 3 or !std.mem.startsWith(u8, ver, "1.")) return error.InvalidXmlDecl;
        for (ver[2..]) |c| {
            if (!std.ascii.isDigit(c)) return error.InvalidXmlDecl;
        }

        var decl = ast.XmlDecl{ .version = ver };

        var had_space = self.skipS();

        // Optional `encoding`
        if (had_space and self.startsWith("encoding")) {
            self.pos += 8;
            _ = self.skipS();
            if (self.peek() != '=') return error.InvalidXmlDecl;
            self.pos += 1;
            _ = self.skipS();
            const enc = try self.parseQuotedLiteral();
            if (enc.len == 0 or !std.ascii.isAlphabetic(enc[0])) return error.InvalidXmlDecl;
            for (enc[1..]) |c| {
                if (!(std.ascii.isAlphanumeric(c) or c == '.' or c == '_' or c == '-')) return error.InvalidXmlDecl;
            }
            decl.encoding = enc;
            had_space = self.skipS();
        }

        // Optional `standalone`
        if (had_space and self.startsWith("standalone")) {
            self.pos += 10;
            _ = self.skipS();
            if (self.peek() != '=') return error.InvalidXmlDecl;
            self.pos += 1;
            _ = self.skipS();
            const sa = try self.parseQuotedLiteral();
            if (std.mem.eql(u8, sa, "yes")) {
                decl.standalone = true;
            } else if (std.mem.eql(u8, sa, "no")) {
                decl.standalone = false;
            } else {
                return error.InvalidXmlDecl;
            }
            _ = self.skipS();
        }

        if (!self.startsWith("?>")) return error.InvalidXmlDecl;
        self.pos += 2;
        return decl;
    }

    fn parseQuotedLiteral(self: *Parser) ParseError![]const u8 {
        const q = self.peek() orelse return error.UnexpectedEof;
        if (q != '"' and q != '\'') return error.UnexpectedToken;
        self.pos += 1;
        const start = self.pos;
        while (self.pos < self.input.len and self.input[self.pos] != q) : (self.pos += 1) {}
        if (self.pos >= self.input.len) return error.UnexpectedEof;
        const val = self.input[start..self.pos];
        self.pos += 1;
        return val;
    }

    fn parseMisc(self: *Parser, out: *std.ArrayListUnmanaged(*ast.Node)) ParseError!void {
        while (!self.atEof()) {
            if (self.skipS()) continue;
            if (self.startsWith("<!--")) {
                const n = try self.parseComment();
                try out.append(self.alloc, n);
                continue;
            }
            if (self.startsWith("<?")) {
                const n = try self.parsePI();
                try out.append(self.alloc, n);
                continue;
            }
            break;
        }
    }

    fn parseComment(self: *Parser) ParseError!*ast.Node {
        if (!self.startsWith("<!--")) return error.InvalidComment;
        self.pos += 4;
        const start = self.pos;
        while (self.pos + 2 < self.input.len) {
            if (self.input[self.pos] == '-' and self.input[self.pos + 1] == '-') {
                if (self.input[self.pos + 2] == '>') {
                    const data = self.input[start..self.pos];
                    self.pos += 3;
                    return try self.newNode(.comment, "", data);
                }
                // `--` is strictly forbidden inside XML 1.0 comments!
                return error.InvalidComment;
            }
            self.pos += 1;
        }
        return error.InvalidComment;
    }

    fn parsePI(self: *Parser) ParseError!*ast.Node {
        if (!self.startsWith("<?")) return error.InvalidPI;
        self.pos += 2;
        const target = try self.parseName();
        // `xml` in any case is reserved and forbidden as a PI target (W3C §2.6)
        if (std.ascii.eqlIgnoreCase(target, "xml")) return error.InvalidPI;

        var data: []const u8 = "";
        if (self.startsWith("?>")) {
            self.pos += 2;
        } else {
            if (!self.skipS()) return error.InvalidPI;
            const start = self.pos;
            const end = std.mem.indexOfPos(u8, self.input, self.pos, "?>") orelse return error.InvalidPI;
            data = self.input[start..end];
            self.pos = end + 2;
        }
        return try self.newNode(.processing_instruction, target, data);
    }

    fn parseCdata(self: *Parser) ParseError!*ast.Node {
        if (!self.startsWith("<![CDATA[")) return error.InvalidCdata;
        self.pos += 9;
        const start = self.pos;
        const end = std.mem.indexOfPos(u8, self.input, self.pos, "]]>") orelse return error.InvalidCdata;
        const data = self.input[start..end];
        self.pos = end + 3;
        return try self.newNode(.cdata, "", data);
    }

    fn parseName(self: *Parser) ParseError![]const u8 {
        if (self.atEof()) return error.InvalidName;
        const start = self.pos;
        const b0 = self.input[self.pos];
        if (b0 < 0x80) {
            if (!uni.isAsciiNameStart(b0)) return error.InvalidName;
            self.pos += 1;
        } else {
            const first = uni.decodeUtf8(self.input, self.pos) catch return error.InvalidUtf8;
            if (!uni.isNameStartChar(first.cp)) return error.InvalidName;
            self.pos += first.len;
        }
        while (self.pos < self.input.len) {
            const b = self.input[self.pos];
            if (b < 0x80) {
                if (!uni.isAsciiNameChar(b)) break;
                self.pos += 1;
            } else {
                const d = uni.decodeUtf8(self.input, self.pos) catch return error.InvalidUtf8;
                if (!uni.isNameChar(d.cp)) break;
                self.pos += d.len;
            }
        }
        return self.input[start..self.pos];
    }

    fn parseDoctype(self: *Parser) ParseError!void {
        self.pos += 9; // consume "<!DOCTYPE"
        if (!self.skipS()) return error.InvalidDoctype;
        _ = try self.parseName();
        const had_s = self.skipS();

        // Optional ExternalID (SYSTEM "..." | PUBLIC "..." "...")
        if (had_s and (self.startsWith("SYSTEM") or self.startsWith("PUBLIC"))) {
            self.has_external_dtd = true;
            try self.skipExternalId();
            _ = self.skipS();
        }

        // Optional internal subset `[ ... ]`
        if (self.peek() == '[') {
            self.pos += 1;
            try self.parseIntSubset();
            _ = self.skipS();
        }

        if (self.peek() != '>') return error.InvalidDoctype;
        self.pos += 1;
    }

    fn skipExternalId(self: *Parser) ParseError!void {
        if (self.startsWith("SYSTEM")) {
            self.pos += 6;
            if (!self.skipS()) return error.InvalidDoctype;
            _ = try self.parseQuotedLiteral();
        } else if (self.startsWith("PUBLIC")) {
            self.pos += 6;
            if (!self.skipS()) return error.InvalidDoctype;
            const pubid = try self.parseQuotedLiteral();
            for (pubid) |c| {
                if (!uni.isPubidChar(c)) return error.InvalidDoctype;
            }
            if (!self.skipS()) return error.InvalidDoctype;
            _ = try self.parseQuotedLiteral();
        } else {
            return error.InvalidDoctype;
        }
    }

    fn parseIntSubset(self: *Parser) ParseError!void {
        // Allocate discarded DTD comments, PIs, and ATTLIST defaults in scratch so
        // Document.arena retains zero dead memory. Keep `node_count` active during
        // parsing to enforce `limits.max_nodes` anti-DoS, then restore it on exit.
        const saved_alloc = self.alloc;
        const saved_node_count = self.node_count;
        self.alloc = self.scratch;
        defer {
            self.alloc = saved_alloc;
            self.node_count = saved_node_count;
        }

        while (!self.atEof()) {
            if (self.skipS()) continue;
            if (self.peek() == ']') {
                self.pos += 1;
                return;
            }
            if (self.startsWith("<!--")) {
                _ = try self.parseComment();
                continue;
            }
            if (self.startsWith("<?")) {
                _ = try self.parsePI();
                continue;
            }
            if (self.peek() == '%') {
                // Parameter entity reference `%Name;`
                self.pos += 1;
                _ = try self.parseName();
                if (self.peek() != ';') return error.InvalidDoctype;
                self.pos += 1;
                self.has_external_dtd = true;
                continue;
            }
            if (self.startsWith("<!ENTITY")) {
                try self.parseEntityDecl();
                continue;
            }
            if (self.startsWith("<!ELEMENT")) {
                try self.parseElementDecl();
                continue;
            }
            if (self.startsWith("<!ATTLIST")) {
                try self.parseAttlistDecl();
                continue;
            }
            if (self.startsWith("<!NOTATION")) {
                try self.parseNotationDecl();
                continue;
            }
            return error.InvalidDoctype;
        }
        return error.InvalidDoctype;
    }

    fn parseEntityDecl(self: *Parser) ParseError!void {
        self.pos += 8; // consume "<!ENTITY"
        if (!self.skipS()) return error.InvalidDoctype;

        var is_pe = false;
        if (self.peek() == '%') {
            is_pe = true;
            self.pos += 1;
            if (!self.skipS()) return error.InvalidDoctype;
        }

        const name = try self.parseName();
        if (!self.skipS()) return error.InvalidDoctype;

        const q = self.peek() orelse return error.InvalidDoctype;
        if (q == '"' or q == '\'') {
            // Internal entity value
            const raw_val = try self.parseQuotedLiteral();
            // Validate and expand char refs inside entity value; reject bare `%` in internal subset
            const expanded = try self.processEntityValue(raw_val);
            _ = self.skipS();
            if (self.peek() != '>') return error.InvalidDoctype;
            self.pos += 1;

            if (!is_pe and !self.entities.contains(name)) {
                try self.entities.put(self.scratch, name, .{ .value = expanded, .is_external = false });
            }
        } else if (self.startsWith("SYSTEM") or self.startsWith("PUBLIC")) {
            try self.skipExternalId();
            const had_s = self.skipS();
            var is_unparsed = false;
            if (!is_pe and had_s and self.startsWith("NDATA")) {
                is_unparsed = true;
                self.pos += 5;
                if (!self.skipS()) return error.InvalidDoctype;
                _ = try self.parseName();
                _ = self.skipS();
            }
            if (self.peek() != '>') return error.InvalidDoctype;
            self.pos += 1;

            if (!is_pe and !self.entities.contains(name)) {
                try self.entities.put(self.scratch, name, .{ .value = "", .is_external = true, .is_unparsed = is_unparsed });
            }
        } else {
            return error.InvalidDoctype;
        }
    }

    /// Processes an internal entity declaration value: expands `&#...;` char refs,
    /// validates `&Name;` syntax, and rejects `%` (WFC: PEs in Internal Subset).
    /// Allocated in `self.scratch` (never retained in `Document.arena`).
    fn processEntityValue(self: *Parser, raw: []const u8) ParseError![]const u8 {
        var out: std.ArrayListUnmanaged(u8) = .empty;
        errdefer out.deinit(self.scratch);

        var i: usize = 0;
        while (i < raw.len) {
            if (raw[i] == '%') return error.InvalidDoctype;
            if (raw[i] == '&') {
                if (i + 1 < raw.len and raw[i + 1] == '#') {
                    const cref = try parseCharRefAt(raw, i);
                    var ubuf: [4]u8 = undefined;
                    const ulen = std.unicode.utf8Encode(cref.cp, &ubuf) catch return error.InvalidCharRef;
                    try out.appendSlice(self.scratch, ubuf[0..ulen]);
                    i = cref.next;
                } else {
                    // Validate `&Name;` syntax; keep literal for expansion on reference
                    const semi = std.mem.indexOfScalarPos(u8, raw, i + 1, ';') orelse return error.InvalidEntityRef;
                    const ename = raw[i + 1 .. semi];
                    if (!isValidName(ename)) return error.InvalidEntityRef;
                    try out.appendSlice(self.scratch, raw[i .. semi + 1]);
                    i = semi + 1;
                }
            } else {
                try out.append(self.scratch, raw[i]);
                i += 1;
            }
        }
        return try out.toOwnedSlice(self.scratch);
    }

    /// W3C XML 1.0 §3.2 [45]-[51]: `<!ELEMENT S Name S contentspec S? '>'`
    fn parseElementDecl(self: *Parser) ParseError!void {
        self.pos += 9; // consume "<!ELEMENT"
        if (!self.skipS()) return error.InvalidDoctype;
        _ = try self.parseName();
        if (!self.skipS()) return error.InvalidDoctype;

        if (self.startsWith("EMPTY")) {
            self.pos += 5;
        } else if (self.startsWith("ANY")) {
            self.pos += 3;
        } else if (self.peek() == '(') {
            try self.parseContentSpecGroup(true);
        } else {
            return error.InvalidDoctype;
        }

        _ = self.skipS();
        if (self.peek() != '>') return error.InvalidDoctype;
        self.pos += 1;
    }

    fn parseContentSpecGroup(self: *Parser, allow_mixed: bool) ParseError!void {
        self.depth += 1;
        if (self.depth > limits.max_depth) return error.DepthLimitExceeded;
        defer self.depth -= 1;

        if (self.peek() != '(') return error.InvalidDoctype;
        self.pos += 1;
        _ = self.skipS();

        // Mixed content: `(#PCDATA)` or `(#PCDATA | Name | ...)*`
        if (self.startsWith("#PCDATA")) {
            if (!allow_mixed) return error.InvalidDoctype;
            self.pos += 7;
            _ = self.skipS();
            var has_names = false;
            while (self.peek() == '|') {
                has_names = true;
                self.pos += 1;
                _ = self.skipS();
                _ = try self.parseName();
                _ = self.skipS();
            }
            if (self.peek() != ')') return error.InvalidDoctype;
            self.pos += 1;
            if (self.peek() == '*') {
                self.pos += 1;
            } else if (has_names) {
                return error.InvalidDoctype; // `(#PCDATA | a)` without `*` is forbidden!
            } else if (self.peek() == '+' or self.peek() == '?') {
                return error.InvalidDoctype; // `(#PCDATA)+` / `(#PCDATA)?` forbidden!
            }
            return;
        }

        // Children content: choice (`|`) or seq (`,`) — cannot mix at same level
        try self.parseCp();
        _ = self.skipS();
        var sep: u8 = 0;
        while (self.peek() == '|' or self.peek() == ',') {
            const c = self.peek().?;
            if (sep == 0) {
                sep = c;
            } else if (sep != c) {
                return error.InvalidDoctype;
            }
            self.pos += 1;
            _ = self.skipS();
            try self.parseCp();
            _ = self.skipS();
        }
        if (self.peek() != ')') return error.InvalidDoctype;
        self.pos += 1;
        if (self.peek() == '?' or self.peek() == '*' or self.peek() == '+') {
            self.pos += 1;
        }
    }

    fn parseCp(self: *Parser) ParseError!void {
        if (self.peek() == '(') {
            try self.parseContentSpecGroup(false);
        } else {
            _ = try self.parseName();
            if (self.peek() == '?' or self.peek() == '*' or self.peek() == '+') {
                self.pos += 1;
            }
        }
    }

    /// W3C XML 1.0 §3.3 [52]-[60]: `<!ATTLIST S Name AttDef* S? '>'`
    fn parseAttlistDecl(self: *Parser) ParseError!void {
        self.pos += 9; // consume "<!ATTLIST"
        if (!self.skipS()) return error.InvalidDoctype;
        _ = try self.parseName();

        while (!self.atEof()) {
            const had_s = self.skipS();
            if (self.peek() == '>') {
                self.pos += 1;
                return;
            }
            if (!had_s) return error.InvalidDoctype;
            // AttDef: Name S AttType S DefaultDecl
            _ = try self.parseName();
            if (!self.skipS()) return error.InvalidDoctype;
            try self.parseAttType();
            if (!self.skipS()) return error.InvalidDoctype;
            try self.parseDefaultDecl();
        }
        return error.InvalidDoctype;
    }

    fn parseAttType(self: *Parser) ParseError!void {
        if (self.peek() == '(') {
            // Enumeration: '(' S? Nmtoken (S? '|' S? Nmtoken)* S? ')'
            self.pos += 1;
            _ = self.skipS();
            try self.parseNmtoken();
            _ = self.skipS();
            while (self.peek() == '|') {
                self.pos += 1;
                _ = self.skipS();
                try self.parseNmtoken();
                _ = self.skipS();
            }
            if (self.peek() != ')') return error.InvalidDoctype;
            self.pos += 1;
            return;
        }

        const kw = try self.parseName();
        if (std.mem.eql(u8, kw, "CDATA") or
            std.mem.eql(u8, kw, "ID") or
            std.mem.eql(u8, kw, "IDREF") or
            std.mem.eql(u8, kw, "IDREFS") or
            std.mem.eql(u8, kw, "ENTITY") or
            std.mem.eql(u8, kw, "ENTITIES") or
            std.mem.eql(u8, kw, "NMTOKEN") or
            std.mem.eql(u8, kw, "NMTOKENS"))
        {
            return;
        }
        if (std.mem.eql(u8, kw, "NOTATION")) {
            if (!self.skipS()) return error.InvalidDoctype;
            if (self.peek() != '(') return error.InvalidDoctype;
            self.pos += 1;
            _ = self.skipS();
            _ = try self.parseName();
            _ = self.skipS();
            while (self.peek() == '|') {
                self.pos += 1;
                _ = self.skipS();
                _ = try self.parseName();
                _ = self.skipS();
            }
            if (self.peek() != ')') return error.InvalidDoctype;
            self.pos += 1;
            return;
        }
        return error.InvalidDoctype;
    }

    fn parseNmtoken(self: *Parser) ParseError!void {
        const start = self.pos;
        while (self.pos < self.input.len) {
            const b = self.input[self.pos];
            if (b < 0x80) {
                if (!uni.isAsciiNameChar(b)) break;
                self.pos += 1;
            } else {
                const d = uni.decodeUtf8(self.input, self.pos) catch return error.InvalidUtf8;
                if (!uni.isNameChar(d.cp)) break;
                self.pos += d.len;
            }
        }
        if (self.pos == start) return error.InvalidDoctype;
    }

    fn parseDefaultDecl(self: *Parser) ParseError!void {
        if (self.startsWith("#REQUIRED")) {
            self.pos += 9;
        } else if (self.startsWith("#IMPLIED")) {
            self.pos += 8;
        } else if (self.startsWith("#FIXED")) {
            self.pos += 6;
            if (!self.skipS()) return error.InvalidDoctype;
            _ = try self.parseAttributeValue();
        } else {
            _ = try self.parseAttributeValue();
        }
    }

    /// W3C XML 1.0 §4.7 [82]-[83]: `<!NOTATION S Name S (ExternalID | PublicID) S? '>'`
    fn parseNotationDecl(self: *Parser) ParseError!void {
        self.pos += 10; // consume "<!NOTATION"
        if (!self.skipS()) return error.InvalidDoctype;
        _ = try self.parseName();
        if (!self.skipS()) return error.InvalidDoctype;

        if (self.startsWith("SYSTEM")) {
            self.pos += 6;
            if (!self.skipS()) return error.InvalidDoctype;
            _ = try self.parseQuotedLiteral();
        } else if (self.startsWith("PUBLIC")) {
            self.pos += 6;
            if (!self.skipS()) return error.InvalidDoctype;
            const pubid = try self.parseQuotedLiteral();
            for (pubid) |c| {
                if (!uni.isPubidChar(c)) return error.InvalidDoctype;
            }
            const had_s = self.skipS();
            if (had_s and (self.peek() == '"' or self.peek() == '\'')) {
                _ = try self.parseQuotedLiteral();
            }
        } else {
            return error.InvalidDoctype;
        }

        _ = self.skipS();
        if (self.peek() != '>') return error.InvalidDoctype;
        self.pos += 1;
    }

    fn parseElement(self: *Parser) ParseError!*ast.Node {
        if (self.peek() != '<') return error.UnexpectedToken;
        self.depth += 1;
        if (self.depth > limits.max_depth) return error.DepthLimitExceeded;
        defer self.depth -= 1;

        self.pos += 1; // consume '<'
        const tag_name = try self.parseName();
        const elem = try self.newNode(.element, tag_name, "");

        // Attributes: (S Attribute)* S?
        var attr_set: std.StringHashMapUnmanaged(void) = .empty;
        var closed_start_tag = false;
        while (!self.atEof()) {
            const had_s = self.skipS();
            if (self.startsWith("/>")) {
                self.pos += 2;
                return elem;
            }
            if (self.peek() == '>') {
                self.pos += 1;
                closed_start_tag = true;
                break;
            }
            if (!had_s) return error.UnexpectedToken;

            const raw_attr_name = try self.parseName();
            if (elem.attrs.items.len < 16) {
                if (elem.hasAttr(raw_attr_name)) return error.DuplicateAttribute;
            } else {
                if (attr_set.count() == 0) {
                    try attr_set.ensureTotalCapacity(self.scratch, 32);
                    for (elem.attrs.items) |existing| {
                        attr_set.putAssumeCapacity(existing.name, {});
                    }
                }
                const gop = try attr_set.getOrPut(self.scratch, raw_attr_name);
                if (gop.found_existing) return error.DuplicateAttribute;
            }
            const attr_name = if (self.entity_stack.items.len > 0)
                try self.alloc.dupe(u8, raw_attr_name)
            else
                raw_attr_name;
            _ = self.skipS();
            if (self.peek() != '=') return error.UnexpectedToken;
            self.pos += 1;
            _ = self.skipS();
            const attr_val = try self.parseAttributeValue();
            try elem.attrs.append(self.alloc, .{ .name = attr_name, .value = attr_val });
        }
        if (!closed_start_tag) return error.UnexpectedEof;

        // Element content until `</tag_name S?>`
        try self.parseContent(elem, true);

        // Expect matching closing tag
        if (!self.startsWith("</")) return error.MismatchedTag;
        self.pos += 2;
        const close_name = try self.parseName();
        if (!std.mem.eql(u8, close_name, tag_name)) return error.MismatchedTag;
        _ = self.skipS();
        if (self.peek() != '>') return error.MismatchedTag;
        self.pos += 1;

        return elem;
    }

    /// Parses attribute value with W3C XML 1.0 §3.3.3 normalization.
    fn parseAttributeValue(self: *Parser) ParseError![]const u8 {
        const q = self.peek() orelse return error.UnexpectedEof;
        if (q != '"' and q != '\'') return error.UnexpectedToken;
        self.pos += 1;
        const start = self.pos;
        var needs_norm = false;
        while (self.pos < self.input.len and self.input[self.pos] != q) {
            const c = self.input[self.pos];
            if (c == '<') return error.UnescapedLessThanInAttr;
            if (c == '&' or c == '\t' or c == '\n' or c == '\r') needs_norm = true;
            self.pos += 1;
        }
        if (self.pos >= self.input.len) return error.UnexpectedEof;
        const raw = self.input[start..self.pos];
        self.pos += 1; // consume closing quote

        // Zero-copy fast-path when no normalization is needed and not inside a scratch entity
        if (!needs_norm) {
            if (self.entity_stack.items.len == 0) return raw;
            return try self.alloc.dupe(u8, raw);
        }

        var tmp: std.ArrayListUnmanaged(u8) = .empty;
        try tmp.ensureTotalCapacity(self.scratch, raw.len);
        try self.expandAttrValue(raw, &tmp);
        return try self.alloc.dupe(u8, tmp.items);
    }

    fn expandAttrValue(self: *Parser, raw: []const u8, out: *std.ArrayListUnmanaged(u8)) ParseError!void {
        var i: usize = 0;
        while (i < raw.len) {
            const c = raw[i];
            if (c == '<') return error.UnescapedLessThanInAttr;
            if (c == '\t' or c == '\n' or c == '\r') {
                try out.append(self.scratch, ' ');
                i += 1;
            } else if (c == '&') {
                if (i + 1 < raw.len and raw[i + 1] == '#') {
                    const cref = try parseCharRefAt(raw, i);
                    var ubuf: [4]u8 = undefined;
                    const ulen = std.unicode.utf8Encode(cref.cp, &ubuf) catch return error.InvalidCharRef;
                    try out.appendSlice(self.scratch, ubuf[0..ulen]);
                    i = cref.next;
                } else {
                    const semi = std.mem.indexOfScalarPos(u8, raw, i + 1, ';') orelse return error.InvalidEntityRef;
                    const ename = raw[i + 1 .. semi];
                    if (!isValidName(ename)) return error.InvalidEntityRef;
                    if (predefinedEntity(ename)) |val| {
                        try out.appendSlice(self.scratch, val);
                    } else if (self.entities.get(ename)) |edef| {
                        if (edef.is_external) return error.InvalidEntityRef;
                        try self.pushEntity(ename, edef.value.len);
                        defer _ = self.entity_stack.pop();
                        try self.expandAttrValue(edef.value, out);
                    } else if (!self.has_external_dtd or self.standalone_yes) {
                        return error.InvalidEntityRef;
                    }
                    i = semi + 1;
                }
            } else {
                const chunk_start = i;
                i += 1;
                while (i < raw.len) : (i += 1) {
                    const ch = raw[i];
                    if (ch == '<' or ch == '&' or ch == '\t' or ch == '\n' or ch == '\r') break;
                }
                try out.appendSlice(self.scratch, raw[chunk_start..i]);
            }
        }
    }

    fn flushTextBuf(self: *Parser, parent: *ast.Node, text_buf: *std.ArrayListUnmanaged(u8)) ParseError!void {
        if (text_buf.items.len == 0) return;
        self.node_count += 1;
        if (self.node_count > limits.max_nodes) return error.NodeLimitExceeded;
        const owned = try self.alloc.dupe(u8, text_buf.items);
        const n = try self.alloc.create(ast.Node);
        n.* = .{ .kind = .text, .name = "", .data = owned };
        try parent.children.append(self.alloc, n);
        text_buf.items.len = 0;
    }

    fn parseContent(self: *Parser, parent: *ast.Node, expect_close: bool) ParseError!void {
        var text_buf: std.ArrayListUnmanaged(u8) = .empty;

        while (!self.atEof()) {
            const c = self.input[self.pos];
            if (c == '<') {
                // Flush pending text
                try self.flushTextBuf(parent, &text_buf);
                if (self.startsWith("</")) {
                    if (!expect_close) return error.UnexpectedToken;
                    return;
                }
                if (self.startsWith("<!--")) {
                    try parent.children.append(self.alloc, try self.parseComment());
                } else if (self.startsWith("<![CDATA[")) {
                    try parent.children.append(self.alloc, try self.parseCdata());
                } else if (self.startsWith("<?")) {
                    try parent.children.append(self.alloc, try self.parsePI());
                } else {
                    try parent.children.append(self.alloc, try self.parseElement());
                }
            } else if (c == '&') {
                if (self.pos + 1 < self.input.len and self.input[self.pos + 1] == '#') {
                    const cref = try parseCharRefAt(self.input, self.pos);
                    var ubuf: [4]u8 = undefined;
                    const ulen = std.unicode.utf8Encode(cref.cp, &ubuf) catch return error.InvalidCharRef;
                    try text_buf.appendSlice(self.scratch, ubuf[0..ulen]);
                    self.pos = cref.next;
                } else {
                    const semi = std.mem.indexOfScalarPos(u8, self.input, self.pos + 1, ';') orelse return error.InvalidEntityRef;
                    const ename = self.input[self.pos + 1 .. semi];
                    if (!isValidName(ename)) return error.InvalidEntityRef;
                    self.pos = semi + 1;

                    if (predefinedEntity(ename)) |val| {
                        try text_buf.appendSlice(self.scratch, val);
                    } else if (self.entities.get(ename)) |edef| {
                        if (edef.is_unparsed) return error.InvalidEntityRef;
                        if (!edef.is_external) {
                            try self.pushEntity(ename, edef.value.len);
                            defer _ = self.entity_stack.pop();
                            // If entity replacement contains markup or `&`, parse it recursively as content!
                            if (std.mem.indexOfAny(u8, edef.value, "<&") != null) {
                                try self.flushTextBuf(parent, &text_buf);
                                const saved_input = self.input;
                                const saved_pos = self.pos;
                                self.input = edef.value;
                                self.pos = 0;
                                defer {
                                    self.input = saved_input;
                                    self.pos = saved_pos;
                                }
                                try self.parseContent(parent, false);
                            } else {
                                if (std.mem.indexOf(u8, edef.value, "]]>") != null) return error.IllegalCdataEndInText;
                                try text_buf.appendSlice(self.scratch, edef.value);
                            }
                        }
                    } else if (!self.has_external_dtd or self.standalone_yes) {
                        return error.InvalidEntityRef;
                    }
                }
            } else {
                const text_start = self.pos;
                while (self.pos < self.input.len) {
                    const ch = self.input[self.pos];
                    if (ch == '<' or ch == '&') break;
                    // W3C §2.4: `]]>` is strictly forbidden in character data!
                    if (ch == ']' and self.startsWith("]]>")) return error.IllegalCdataEndInText;
                    self.pos += 1;
                }
                const chunk = self.input[text_start..self.pos];
                if (text_buf.items.len == 0 and (self.atEof() or self.input[self.pos] == '<')) {
                    // Zero-copy fast-path when no entities/char-refs are present (`newNode` dupes if inside entity)
                    const t = try self.newNode(.text, "", chunk);
                    try parent.children.append(self.alloc, t);
                } else {
                    try text_buf.appendSlice(self.scratch, chunk);
                }
            }
        }

        try self.flushTextBuf(parent, &text_buf);
    }

    fn pushEntity(self: *Parser, name: []const u8, add_bytes: usize) ParseError!void {
        for (self.entity_stack.items) |active| {
            if (std.mem.eql(u8, active, name)) return error.RecursiveEntity;
        }
        if (self.entity_stack.items.len >= limits.max_entity_depth) return error.EntityExpansionLimitExceeded;
        self.entity_expansions += 1;
        if (self.entity_expansions > limits.max_entity_expansions) return error.EntityExpansionLimitExceeded;
        self.expanded_bytes +|= add_bytes;
        if (self.expanded_bytes > limits.max_expanded_bytes) return error.EntityExpansionLimitExceeded;
        try self.entity_stack.append(self.scratch, name);
    }

    fn newNode(self: *Parser, kind: ast.NodeKind, name: []const u8, data: []const u8) ParseError!*ast.Node {
        self.node_count += 1;
        if (self.node_count > limits.max_nodes) return error.NodeLimitExceeded;
        // Lifetime safety: when expanding an entity (`self.input` points into `scratch`),
        // copy any slice into `doc.allocator()` so no AST node ever points into `scratch`.
        const owned_name = if (self.entity_stack.items.len > 0 and name.len > 0)
            try self.alloc.dupe(u8, name)
        else
            name;
        const owned_data = if (self.entity_stack.items.len > 0 and data.len > 0)
            try self.alloc.dupe(u8, data)
        else
            data;
        const n = try self.alloc.create(ast.Node);
        n.* = .{ .kind = kind, .name = owned_name, .data = owned_data };
        return n;
    }
};

fn predefinedEntity(name: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, name, "lt")) return "<";
    if (std.mem.eql(u8, name, "gt")) return ">";
    if (std.mem.eql(u8, name, "amp")) return "&";
    if (std.mem.eql(u8, name, "apos")) return "'";
    if (std.mem.eql(u8, name, "quot")) return "\"";
    return null;
}

const CharRef = struct { cp: u21, next: usize };

fn parseCharRefAt(s: []const u8, start: usize) ParseError!CharRef {
    if (start + 3 >= s.len or s[start] != '&' or s[start + 1] != '#') return error.InvalidCharRef;
    var i = start + 2;
    var val: u32 = 0;
    if (s[i] == 'x') {
        i += 1;
        const dstart = i;
        while (i < s.len and s[i] != ';') : (i += 1) {
            const c = s[i];
            const d: u32 = switch (c) {
                '0'...'9' => c - '0',
                'a'...'f' => c - 'a' + 10,
                'A'...'F' => c - 'A' + 10,
                else => return error.InvalidCharRef,
            };
            val = val *| 16 +| d;
        }
        if (i == dstart or i >= s.len or s[i] != ';') return error.InvalidCharRef;
    } else {
        const dstart = i;
        while (i < s.len and s[i] != ';') : (i += 1) {
            const c = s[i];
            if (c < '0' or c > '9') return error.InvalidCharRef;
            val = val *| 10 +| (c - '0');
        }
        if (i == dstart or i >= s.len or s[i] != ';') return error.InvalidCharRef;
    }
    if (val > 0x10FFFF) return error.InvalidCharRef;
    const cp: u21 = @intCast(val);
    if (!uni.isXmlChar(cp)) return error.InvalidCharRef;
    return .{ .cp = cp, .next = i + 1 };
}

fn isValidName(s: []const u8) bool {
    if (s.len == 0) return false;
    var i: usize = 0;
    if (s[0] < 0x80) {
        if (!uni.isAsciiNameStart(s[0])) return false;
        i = 1;
    } else {
        const first = uni.decodeUtf8(s, 0) catch return false;
        if (!uni.isNameStartChar(first.cp)) return false;
        i = first.len;
    }
    while (i < s.len) {
        const b = s[i];
        if (b < 0x80) {
            if (!uni.isAsciiNameChar(b)) return false;
            i += 1;
        } else {
            const d = uni.decodeUtf8(s, i) catch return false;
            if (!uni.isNameChar(d.cp)) return false;
            i += d.len;
        }
    }
    return true;
}
