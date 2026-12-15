//! Official W3C XML 1.0 Fifth Edition Conformance Suite Runner (xmltest + oasis standalone).
const std = @import("std");
const zxml = @import("zxml");

const SuiteDef = struct {
    name: []const u8,
    base_dir: []const u8,
    manifest: []const u8,
};

const suites = [_]SuiteDef{
    .{ .name = "xmltest", .base_dir = "tests/xmlconf/xmltest", .manifest = "tests/xmlconf/xmltest/xmltest.xml" },
    .{ .name = "oasis", .base_dir = "tests/xmlconf/oasis", .manifest = "tests/xmlconf/oasis/oasis.xml" },
};

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.gpa;
    const io = init.io;

    var stdout_buf: [8192]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(io, &stdout_buf);
    const stdout = &stdout_writer.interface;

    var grand_total: usize = 0;
    var grand_pass: usize = 0;
    var printed_fails: usize = 0;

    for (suites) |suite| {
        const raw = try std.Io.Dir.cwd().readFileAlloc(io, suite.manifest, gpa, .limited(8 * 1024 * 1024));
        defer gpa.free(raw);

        var manifest_doc = try zxml.parse(gpa, raw);
        defer manifest_doc.deinit();

        var s_total: usize = 0;
        var s_pass: usize = 0;

        try runTestsInNode(gpa, io, stdout, suite.name, suite.base_dir, manifest_doc.root.?, &s_total, &s_pass, &printed_fails);

        grand_total += s_total;
        grand_pass += s_pass;
        const pct: f64 = if (s_total > 0) @as(f64, @floatFromInt(s_pass)) * 100.0 / @as(f64, @floatFromInt(s_total)) else 0.0;
        try stdout.print("  {s:<12} {d:>4} / {d:<4} ({d:.1}%)\n", .{ suite.name, s_pass, s_total, pct });
    }

    const total_pct: f64 = if (grand_total > 0) @as(f64, @floatFromInt(grand_pass)) * 100.0 / @as(f64, @floatFromInt(grand_total)) else 0.0;
    try stdout.print("----------------------------------------\n", .{});
    try stdout.print("  TOTAL        {d:>4} / {d:<4} ({d:.1}%)\n", .{ grand_pass, grand_total, total_pct });
    try stdout.flush();

    return if (grand_pass == grand_total) 0 else 1;
}

fn runTestsInNode(
    gpa: std.mem.Allocator,
    io: std.Io,
    stdout: *std.Io.Writer,
    suite_name: []const u8,
    base_dir: []const u8,
    node: *const zxml.Node,
    s_total: *usize,
    s_pass: *usize,
    printed_fails: *usize,
) !void {
    if (node.kind == .element and std.mem.eql(u8, node.name, "TEST")) {
        const typ = node.getAttr("TYPE") orelse return;
        const entities = node.getAttr("ENTITIES") orelse "none";
        const uri = node.getAttr("URI") orelse return;
        const id = node.getAttr("ID") orelse uri;
        const edition = node.getAttr("EDITION") orelse "";

        // Non-validating standalone XML 1.0 Fifth Edition well-formedness scope:
        // Skip external-entity tests (`ENTITIES != "none"`), `invalid`/`error` DTD-validation tests,
        // and pre-5th-Edition tests explicitly obsoleted by XML 1.0 5th Edition (EDITION="1 2 3 4").
        if (!std.mem.eql(u8, entities, "none")) return;
        if (std.mem.eql(u8, edition, "1 2 3 4")) return;
        const is_valid = std.mem.eql(u8, typ, "valid");
        const is_not_wf = std.mem.eql(u8, typ, "not-wf");
        if (!is_valid and !is_not_wf) return;

        const path = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ base_dir, uri });
        defer gpa.free(path);
        const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(4 * 1024 * 1024)) catch return;
        defer gpa.free(bytes);

        s_total.* += 1;
        if (is_valid) {
            if (zxml.parse(gpa, bytes)) |doc_ok| {
                var d = doc_ok;
                d.deinit();
                s_pass.* += 1;
            } else |err| {
                if (printed_fails.* < 25) {
                    printed_fails.* += 1;
                    try stdout.print("  FAIL [{s}] valid {s} ({s}): {t}\n", .{ suite_name, id, uri, err });
                }
            }
        } else {
            if (zxml.parse(gpa, bytes)) |doc_ok| {
                var d = doc_ok;
                d.deinit();
                if (printed_fails.* < 25) {
                    printed_fails.* += 1;
                    try stdout.print("  FAIL [{s}] not-wf {s} ({s}): accepted invalid XML\n", .{ suite_name, id, uri });
                }
            } else |_| {
                s_pass.* += 1;
            }
        }
        return;
    }

    for (node.children.items) |ch| {
        if (ch.kind == .element) {
            try runTestsInNode(gpa, io, stdout, suite_name, base_dir, ch, s_total, s_pass, printed_fails);
        }
    }
}
