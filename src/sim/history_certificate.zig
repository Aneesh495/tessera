//! Detached bounded mathematical proof byte format. No file or system data.
const std = @import("std");
const history = @import("abstract_history.zig");
const magic = "THS1";
pub const max_bytes = 8 + history.max_proof_nodes * (4 + 2 * history.max_keys + 1 + 10 * history.max_operations);
pub const CodecError = error{ InvalidProof, TooLarge, Truncated, TrailingBytes, InvalidVersion };

fn pushInt(list: *std.ArrayList(u8), allocator: std.mem.Allocator, comptime T: type, value: T) !void {
    var buf: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &buf, value, .little);
    try list.appendSlice(allocator, &buf);
}

/// Encode the exact supplied node ordering with no padding or machine-size fields.
/// Verification is distinct: callers use verifyNegativeProof on their fixture.
pub fn encode(allocator: std.mem.Allocator, proof: *const history.NegativeProof) ![]u8 {
    if (proof.length == 0 or proof.length > history.max_proof_nodes or
        proof.root != proof.length - 1) return error.InvalidProof;
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.appendSlice(allocator, magic);
    try pushInt(&out, allocator, u16, @intCast(proof.length));
    try pushInt(&out, allocator, u16, @intCast(proof.root));
    for (proof.nodes[0..proof.length], 0..) |node, i| {
        if (node.edge_count > history.max_operations) return error.InvalidProof;
        try pushInt(&out, allocator, u32, node.used);
        for (node.registers) |value| {
            const code: u16 = if (value) |v| @as(u16, v) + 1 else 0;
            try pushInt(&out, allocator, u16, code);
        }
        try pushInt(&out, allocator, u8, @intCast(node.edge_count));
        for (node.edges[0..node.edge_count]) |edge| {
            if (edge.child >= i) return error.InvalidProof;
            try pushInt(&out, allocator, u64, edge.operation_id);
            try pushInt(&out, allocator, u16, @intCast(edge.child));
        }
    }
    if (out.items.len > max_bytes) return error.TooLarge;
    return out.toOwnedSlice(allocator);
}

const Reader = struct {
    bytes: []const u8,
    at: usize = 0,

    fn take(self: *Reader, n: usize) CodecError![]const u8 {
        if (n > self.bytes.len - self.at) return error.Truncated;
        const out = self.bytes[self.at..][0..n];
        self.at += n;
        return out;
    }

    fn integer(self: *Reader, comptime T: type) CodecError!T {
        const source = try self.take(@sizeOf(T));
        var buf: [@sizeOf(T)]u8 = undefined;
        @memcpy(&buf, source);
        return std.mem.readInt(T, &buf, .little);
    }
};

/// Decode only the byte format into a caller-owned bounded proof. The length
/// is not published until the complete artifact is consumed successfully.
pub fn decode(bytes: []const u8, proof: *history.NegativeProof) CodecError!void {
    proof.length = 0;
    proof.root = 0;
    if (bytes.len > max_bytes) return error.TooLarge;
    var reader = Reader{ .bytes = bytes };
    if (!std.mem.eql(u8, try reader.take(magic.len), magic)) return error.InvalidVersion;
    const length: usize = try reader.integer(u16);
    const root: usize = try reader.integer(u16);
    if (length == 0 or length > history.max_proof_nodes or root != length - 1)
        return error.InvalidProof;
    for (0..length) |i| {
        var node = history.ProofNode{ .used = try reader.integer(u32), .registers = @splat(null) };
        for (&node.registers) |*value| {
            const code = try reader.integer(u16);
            if (code > 256) return error.InvalidProof;
            value.* = if (code == 0) null else @as(u8, @intCast(code - 1));
        }
        node.edge_count = try reader.integer(u8);
        if (node.edge_count > history.max_operations) return error.InvalidProof;
        for (node.edges[0..node.edge_count]) |*edge| {
            edge.operation_id = try reader.integer(u64);
            edge.child = try reader.integer(u16);
            if (edge.child >= i) return error.InvalidProof;
        }
        proof.nodes[i] = node;
    }
    if (reader.at != bytes.len) return error.TrailingBytes;
    proof.root = root;
    proof.length = length;
}

fn op(id: u64, key: u8, kind: history.Kind, value: ?u8) history.Operation {
    return .{ .id = id, .key = key, .kind = kind, .value = value, .invoked = 0, .completed = 5 };
}

test "detached byte proof roundtrip and independent fixture replay" {
    const a = std.testing.allocator;
    const ops = [_]history.Operation{ op(1,0,.write,1), op(2,1,.write,2), op(3,0,.read,0) };
    var proof = history.NegativeProof{};
    try std.testing.expectEqual(history.Status.impossible, (try history.proveImpossible(&ops, 100, &proof)).status);
    const bytes = try encode(a, &proof);
    defer a.free(bytes);
    var decoded = history.NegativeProof{};
    try decode(bytes, &decoded);
    try std.testing.expect(try history.verifyNegativeProof(&ops, &decoded));
    const again = try encode(a, &decoded);
    defer a.free(again);
    try std.testing.expectEqualSlices(u8, bytes, again);
    for (0..bytes.len) |n| {
        try std.testing.expectError(error.Truncated, decode(bytes[0..n], &decoded));
        try std.testing.expectEqual(@as(usize, 0), decoded.length);
    }
    const trailing = try a.alloc(u8, bytes.len + 1);
    defer a.free(trailing);
    @memcpy(trailing[0..bytes.len], bytes);
    trailing[bytes.len] = 0;
    try std.testing.expectError(error.TrailingBytes, decode(trailing, &decoded));
    trailing[0] = 'X';
    try std.testing.expectError(error.InvalidVersion, decode(trailing, &decoded));
    // A syntactically valid but mathematically forged root cannot certify.
    try decode(bytes, &decoded);
    decoded.nodes[decoded.root].registers[0] = 0;
    const forged = try encode(a, &decoded);
    defer a.free(forged);
    try decode(forged, &decoded);
    try std.testing.expect(!(try history.verifyNegativeProof(&ops, &decoded)));
    var changed = ops;
    changed[2].value = 1;
    try decode(bytes, &decoded);
    try std.testing.expect(!(try history.verifyNegativeProof(&changed, &decoded)));
}

test "full proof capacity survives deterministic byte roundtrip" {
    const a = std.testing.allocator;
    var ops: [11]history.Operation = undefined;
    for (0..10) |i| ops[i] = op(@intCast(i + 1), @intCast(i % history.max_keys), .write, 1);
    ops[10] = op(11, 0, .read, 0);
    var proof = history.NegativeProof{};
    try std.testing.expectEqual(history.Status.impossible, (try history.proveImpossible(&ops, 1024, &proof)).status);
    const bytes = try encode(a, &proof);
    defer a.free(bytes);
    // Independent fixed width: header + 1024 nodes * 21 bytes + 5120 edges * 10.
    try std.testing.expectEqual(@as(usize, 8 + 1024 * 21 + 5120 * 10), bytes.len);
    var decoded = history.NegativeProof{};
    try decode(bytes, &decoded);
    try std.testing.expect(try history.verifyNegativeProof(&ops, &decoded));
    const again = try encode(a, &decoded);
    defer a.free(again);
    try std.testing.expectEqualSlices(u8, bytes, again);
}
