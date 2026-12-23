const std = @import("std");
const testing = std.testing;
const zxml = @import("zxml");

test "parse well-formed XML 1.0 with declaration, attrs, CDATA, entities, and stringify" {
    const alloc = testing.allocator;
    var doc = try zxml.parse(alloc,
        \\<?xml version="1.0" encoding="UTF-8"?>
        \\<rss version="2.0"><channel><title>z-run &amp; Zig</title><raw><![CDATA[a < b]]></raw></channel></rss>
    );
    defer doc.deinit();

    try testing.expectEqualStrings("1.0", doc.decl.?.version);
    try testing.expectEqualStrings("UTF-8", doc.decl.?.encoding.?);
    const root = doc.root.?;
    try testing.expectEqualStrings("rss", root.name);
    try testing.expectEqualStrings("2.0", root.getAttr("version").?);

    const channel = root.children.items[0];
    try testing.expectEqualStrings("channel", channel.name);
    const title = channel.children.items[0];
    try testing.expectEqualStrings("z-run & Zig", title.children.items[0].data);
    const raw = channel.children.items[1];
    try testing.expectEqual(zxml.NodeKind.cdata, raw.children.items[0].kind);
    try testing.expectEqualStrings("a < b", raw.children.items[0].data);

    const out = try zxml.stringify(alloc, &doc, .{});
    defer alloc.free(out);
    try testing.expectEqualStrings(
        \\<?xml version="1.0" encoding="UTF-8"?><rss version="2.0"><channel><title>z-run &amp; Zig</title><raw><![CDATA[a < b]]></raw></channel></rss>
    , out);
}

test "Billion Laughs entity expansion bomb is blocked cleanly" {
    const alloc = testing.allocator;
    const bomb =
        \\<!DOCTYPE lolz [
        \\  <!ENTITY lol "lol">
        \\  <!ENTITY lol2 "&lol;&lol;&lol;&lol;&lol;&lol;&lol;&lol;&lol;&lol;">
        \\  <!ENTITY lol3 "&lol2;&lol2;&lol2;&lol2;&lol2;&lol2;&lol2;&lol2;&lol2;&lol2;">
        \\  <!ENTITY lol4 "&lol3;&lol3;&lol3;&lol3;&lol3;&lol3;&lol3;&lol3;&lol3;&lol3;">
        \\  <!ENTITY lol5 "&lol4;&lol4;&lol4;&lol4;&lol4;&lol4;&lol4;&lol4;&lol4;&lol4;">
        \\]>
        \\<lolz>&lol5;</lolz>
    ;
    try testing.expectError(error.EntityExpansionLimitExceeded, zxml.parse(alloc, bomb));
}

test "reject duplicate attributes, -- in comments, ]]> in text, and xml PI target" {
    const alloc = testing.allocator;
    try testing.expectError(error.DuplicateAttribute, zxml.parse(alloc, "<a x=\"1\" x=\"2\"/>"));
    try testing.expectError(error.InvalidComment, zxml.parse(alloc, "<!-- bad -- comment --><a/>"));
    try testing.expectError(error.IllegalCdataEndInText, zxml.parse(alloc, "<a>]]></a>"));
    try testing.expectError(error.InvalidPI, zxml.parse(alloc, "<?XML foo?><a/>"));
}

test "entity expansion copies slices into Document arena (no dangling scratch pointers)" {
    const alloc = testing.allocator;
    const xml =
        \\<!DOCTYPE doc [
        \\  <!ENTITY item "<child k='v'>hello world</child>">
        \\]>
        \\<doc>&item;</doc>
    ;
    var doc = try zxml.parse(alloc, xml);
    defer doc.deinit();

    const child = doc.root.?.children.items[0];
    try testing.expectEqualStrings("child", child.name);
    try testing.expectEqualStrings("v", child.getAttr("k").?);
    try testing.expectEqualStrings("hello world", child.children.items[0].data);
}

test "many attributes (>16) use hash set duplicate detection" {
    const alloc = testing.allocator;
    const ok_xml = "<el a0='0' a1='1' a2='2' a3='3' a4='4' a5='5' a6='6' a7='7' a8='8' a9='9' a10='10' a11='11' a12='12' a13='13' a14='14' a15='15' a16='16' a17='17'/>";
    var doc = try zxml.parse(alloc, ok_xml);
    defer doc.deinit();
    try testing.expectEqual(@as(usize, 18), doc.root.?.attrs.items.len);

    const dup_xml = "<el a0='0' a1='1' a2='2' a3='3' a4='4' a5='5' a6='6' a7='7' a8='8' a9='9' a10='10' a11='11' a12='12' a13='13' a14='14' a15='15' a16='16' a3='dup'/>";
    try testing.expectError(error.DuplicateAttribute, zxml.parse(alloc, dup_xml));
}

test "SIMD normalizeInput handles CRLF, UTF-8 multibyte, and huge indent clamping" {
    const alloc = testing.allocator;
    const xml = "<root>\r\n  <msg>¡Hola mundo 🌍 con más de dieciséis bytes!</msg>\r\n</root>\r\n";
    var doc = try zxml.parse(alloc, xml);
    defer doc.deinit();

    const out = try zxml.stringify(alloc, &doc, .{ .indent_spaces = 999_999 });
    defer alloc.free(out);
    try testing.expect(std.mem.indexOf(u8, out, "¡Hola mundo 🌍") != null);
}

test "stringify preserves prolog_misc and epilog_misc in compact and pretty modes" {
    const alloc = testing.allocator;
    const xml =
        \\<?xml version="1.0"?>
        \\<!-- prolog comment -->
        \\<?xml-stylesheet type="text/xsl" href="style.xsl"?>
        \\<root><!-- inner --><?pi data?><child/></root>
        \\<!-- epilog comment -->
        \\<?after?>
    ;
    var doc = try zxml.parse(alloc, xml);
    defer doc.deinit();

    const compact = try zxml.stringify(alloc, &doc, .{});
    defer alloc.free(compact);
    try testing.expectEqualStrings(
        \\<?xml version="1.0"?><!-- prolog comment --><?xml-stylesheet type="text/xsl" href="style.xsl"?><root><!-- inner --><?pi data?><child/></root><!-- epilog comment --><?after?>
    , compact);

    const pretty = try zxml.stringify(alloc, &doc, .{ .indent_spaces = 2 });
    defer alloc.free(pretty);
    try testing.expectEqualStrings(
        "<?xml version=\"1.0\"?>\n" ++
            "<!-- prolog comment -->\n" ++
            "<?xml-stylesheet type=\"text/xsl\" href=\"style.xsl\"?>\n" ++
            "<root>\n" ++
            "  <!-- inner -->\n" ++
            "  <?pi data?>\n" ++
            "  <child/>\n" ++
            "</root>\n" ++
            "<!-- epilog comment -->\n" ++
            "<?after?>\n",
        pretty,
    );
}

test "pretty-print does not corrupt mixed content containing comments or PIs" {
    const alloc = testing.allocator;
    var doc = try zxml.parse(alloc, "<doc><p>Hola <!-- note --><b>mundo</b><?br?>!</p></doc>");
    defer doc.deinit();

    const pretty = try zxml.stringify(alloc, &doc, .{ .indent_spaces = 2 });
    defer alloc.free(pretty);
    try testing.expectEqualStrings(
        "<doc>\n" ++
            "  <p>Hola <!-- note --><b>mundo</b><?br?>!</p>\n" ++
            "</doc>\n",
        pretty,
    );
}

test "DOCTYPE internal subset discarded comments, PIs, and ATTLIST defaults do not inflate doc.node_count" {
    const alloc = testing.allocator;
    const xml =
        \\<!DOCTYPE root [
        \\  <!-- discarded dtd comment 1 -->
        \\  <!-- discarded dtd comment 2 -->
        \\  <?dtd-pi ignored?>
        \\  <!ATTLIST root attr CDATA "default &amp; normalized\tval">
        \\]>
        \\<root><a/></root>
    ;
    var doc = try zxml.parse(alloc, xml);
    defer doc.deinit();

    // Only `<root>` and `<a/>` exist in the Document AST
    try testing.expectEqual(@as(usize, 2), doc.node_count);
}

test "structured Diagnostic reports code, line, column, normalized offset (CRLF), and validate" {
    const alloc = testing.allocator;

    // 1. validate & validateWithDiagnostic clear diag on valid XML
    var ok_diag = zxml.Diagnostic{ .code = .mismatched_tag, .line = 5, .column = 5, .offset = 5 };
    try zxml.validate(alloc, "<root><ok/></root>");
    try zxml.validateWithDiagnostic(alloc, "<root><ok/></root>", &ok_diag);
    try testing.expectEqual(zxml.ErrorCode.ok, ok_diag.code);
    try testing.expectEqual(@as(u32, 0), ok_diag.line);

    // 2. CRLF multiline XML: line and column are exact; offset refers to normalized UTF-8 buffer
    // Original:   "<root>\r\n  <a>\r\n  </b>\r\n</root>"
    // Normalized: "<root>\n  <a>\n  </b>\n</root>"
    //              0123456 789012 345678
    // `</b>` starts on line 3, col 3 (normalized offset 15..19)
    const crlf_bad = "<root>\r\n  <a>\r\n  </b>\r\n</root>";
    var d1: zxml.Diagnostic = .{};
    try testing.expectError(error.MismatchedTag, zxml.parseWithDiagnostic(alloc, crlf_bad, &d1));
    try testing.expectEqual(zxml.ErrorCode.mismatched_tag, d1.code);
    try testing.expectEqualStrings("MISMATCHED_TAG", zxml.diagnostic.codeName(d1.code));
    try testing.expectEqual(@as(u32, 3), d1.line);
    try testing.expect(d1.column >= 3);
    // In normalized buffer, "<root>\n  <a>\n" is 13 bytes (vs 15 in raw CRLF)
    try testing.expect(d1.offset >= 15 and d1.offset <= 19);

    var msg_buf: [256]u8 = undefined;
    const msg = zxml.diagnostic.formatMessage(&msg_buf, d1);
    try testing.expect(std.mem.indexOf(u8, msg, "XML [MISMATCHED_TAG] at 3:") != null);

    // 3. Illegal XML 1.0 character on line 2 with CRLF -> INVALID_XML_CHAR
    // Normalized: "<a/>\n\x01" -> line 2, col 1, normalized offset 5
    const bad_chr = "<a/>\r\n\x01";
    var d2: zxml.Diagnostic = .{};
    try testing.expectError(error.InvalidXmlChar, zxml.validateWithDiagnostic(alloc, bad_chr, &d2));
    try testing.expectEqual(zxml.ErrorCode.invalid_xml_char, d2.code);
    try testing.expectEqual(@as(u32, 2), d2.line);
    try testing.expectEqual(@as(u32, 1), d2.column);
    try testing.expectEqual(@as(usize, 5), d2.offset);

    // 4. Duplicate attribute on line 2 -> DUPLICATE_ATTRIBUTE
    const dup_attr = "<root>\n  <item k=\"1\" k=\"2\"/>\n</root>";
    var d3: zxml.Diagnostic = .{};
    try testing.expectError(error.DuplicateAttribute, zxml.parseWithDiagnostic(alloc, dup_attr, &d3));
    try testing.expectEqual(zxml.ErrorCode.duplicate_attribute, d3.code);
    try testing.expectEqual(@as(u32, 2), d3.line);
}

test "pretty-print skips whitespace-only text nodes when re-serializing indented XML while preserving mixed content" {
    const alloc = testing.allocator;

    var doc = try zxml.parse(alloc, "<root>\n  <a/>\n</root>");
    defer doc.deinit();

    const pretty = try zxml.stringify(alloc, &doc, .{ .indent_spaces = 2 });
    defer alloc.free(pretty);
    try testing.expectEqualStrings("<root>\n  <a/>\n</root>\n", pretty);

    // Re-serializing a second time must be idempotent
    var doc2 = try zxml.parse(alloc, pretty);
    defer doc2.deinit();
    const pretty2 = try zxml.stringify(alloc, &doc2, .{ .indent_spaces = 2 });
    defer alloc.free(pretty2);
    try testing.expectEqualStrings(pretty, pretty2);

    // Mixed content must remain untouched
    var mixed = try zxml.parse(alloc, "<p>hi <b>you</b></p>");
    defer mixed.deinit();
    const mixed_out = try zxml.stringify(alloc, &mixed, .{ .indent_spaces = 2 });
    defer alloc.free(mixed_out);
    try testing.expectEqualStrings("<p>hi <b>you</b></p>\n", mixed_out);
}

test "escapeText encodes CR as &#xD; so text round-trips through stringify and parse" {
    const alloc = testing.allocator;
    var doc = try zxml.parse(alloc, "<a>x&#xD;y</a>");
    defer doc.deinit();
    try testing.expectEqualStrings("x\ry", doc.root.?.children.items[0].data);

    const out = try zxml.stringify(alloc, &doc, .{});
    defer alloc.free(out);
    try testing.expectEqualStrings("<a>x&#xD;y</a>", out);

    var roundtrip = try zxml.parse(alloc, out);
    defer roundtrip.deinit();
    try testing.expectEqualStrings("x\ry", roundtrip.root.?.children.items[0].data);
}

test "internal entity containing ]]> without < or & is rejected" {
    const alloc = testing.allocator;
    const xml = "<!DOCTYPE r [<!ENTITY e \"a]]>b\">]><r>&e;</r>";
    try testing.expectError(error.IllegalCdataEndInText, zxml.parse(alloc, xml));
}

test "unclosed start-tag at EOF reports UnexpectedEof" {
    const alloc = testing.allocator;
    try testing.expectError(error.UnexpectedEof, zxml.parse(alloc, "<root"));
    try testing.expectError(error.UnexpectedEof, zxml.parse(alloc, "<root a=\"1\""));
}

test "stringify returns DepthLimitExceeded when AST exceeds max_depth" {
    const alloc = testing.allocator;
    var doc = zxml.Document.init(alloc);
    defer doc.deinit();
    const da = doc.allocator();

    var cur = try da.create(zxml.Node);
    cur.* = .{ .kind = .element, .name = "n" };
    doc.root = cur;
    for (0..zxml.limits.max_depth + 1) |_| {
        const child = try da.create(zxml.Node);
        child.* = .{ .kind = .element, .name = "n" };
        try cur.children.append(da, child);
        cur = child;
    }

    try testing.expectError(error.DepthLimitExceeded, zxml.stringify(alloc, &doc, .{}));
}

test "computeLineCol measures column in Unicode codepoints rather than UTF-8 bytes" {
    // "café\x01": 'c'(1) 'a'(2) 'f'(3) 'é'(4, 2 bytes) '\x01'(5, byte offset 5)
    const accented = "café\x01";
    const loc1 = zxml.diagnostic.computeLineCol(accented, 5);
    try testing.expectEqual(@as(u32, 1), loc1.line);
    try testing.expectEqual(@as(u32, 5), loc1.column);

    // "a😀b\n€!": line 1 has 'a'(1) '😀'(2, 4 bytes) 'b'(3); line 2 has '€'(1, 3 bytes) '!'(2)
    const emoji = "a😀b\n€!";
    const loc_b = zxml.diagnostic.computeLineCol(emoji, 5);
    try testing.expectEqual(@as(u32, 1), loc_b.line);
    try testing.expectEqual(@as(u32, 3), loc_b.column);
    const loc_bang = zxml.diagnostic.computeLineCol(emoji, 10);
    try testing.expectEqual(@as(u32, 2), loc_bang.line);
    try testing.expectEqual(@as(u32, 2), loc_bang.column);

    // End-to-end diagnostic via parseWithDiagnostic on invalid XML char after emoji
    var diag: zxml.Diagnostic = .{};
    try testing.expectError(error.InvalidXmlChar, zxml.parseWithDiagnostic(testing.allocator, "<a>😀\x01</a>", &diag));
    try testing.expectEqual(@as(u32, 1), diag.line);
    try testing.expectEqual(@as(u32, 5), diag.column);
}
