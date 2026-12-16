//! Arena-backed W3C XML 1.0 Document AST.
const std = @import("std");
const Allocator = std.mem.Allocator;

pub const NodeKind = enum(u8) {
    element = 0,
    text = 1,
    cdata = 2,
    comment = 3,
    processing_instruction = 4,
};

pub const Attribute = struct {
    name: []const u8,
    value: []const u8,
};

pub const Node = struct {
    kind: NodeKind,
    /// Element tag name, or PI target (empty for text/cdata/comment).
    name: []const u8 = "",
    /// Text content, CDATA data, comment text, or PI data.
    data: []const u8 = "",
    attrs: std.ArrayListUnmanaged(Attribute) = .empty,
    children: std.ArrayListUnmanaged(*Node) = .empty,

    pub fn getAttr(self: *const Node, attr_name: []const u8) ?[]const u8 {
        for (self.attrs.items) |a| {
            if (std.mem.eql(u8, a.name, attr_name)) return a.value;
        }
        return null;
    }

    pub fn hasAttr(self: *const Node, attr_name: []const u8) bool {
        return self.getAttr(attr_name) != null;
    }
};

pub const XmlDecl = struct {
    version: []const u8 = "1.0",
    encoding: ?[]const u8 = null,
    standalone: ?bool = null,
};

pub const Document = struct {
    arena: std.heap.ArenaAllocator,
    decl: ?XmlDecl = null,
    root: ?*Node = null,
    /// Top-level misc nodes (comments / PIs) before and after root.
    prolog_misc: std.ArrayListUnmanaged(*Node) = .empty,
    epilog_misc: std.ArrayListUnmanaged(*Node) = .empty,
    node_count: usize = 0,

    pub fn init(backing: Allocator) Document {
        return .{
            .arena = std.heap.ArenaAllocator.init(backing),
        };
    }

    pub fn deinit(self: *Document) void {
        self.arena.deinit();
    }

    pub fn allocator(self: *Document) Allocator {
        return self.arena.allocator();
    }
};
