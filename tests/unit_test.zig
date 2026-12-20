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
