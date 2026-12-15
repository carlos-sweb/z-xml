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
