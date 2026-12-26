//! Native command-line interface for finite mathematical fixtures only.
//! No file, real trace, database, network or clock integration.
const std = @import("std");
const history = @import("abstract_history.zig");

const max_budget: usize = 100_000;
const ParseError = error{InvalidFixture, InvalidBudget};

fn decimal(comptime T: type, token: []const u8) ParseError!T {
    if (token.len == 0 or token.len > 20) return error.InvalidFixture;
    if (token.len > 1 and token[0] == '0') return error.InvalidFixture;
    for (token) |ch| if (ch < '0' or ch > '9') return error.InvalidFixture;
    return std.fmt.parseInt(T, token, 10) catch error.InvalidFixture;
}

/// Format: id,key,r|w,value|-,logical-start,logical-end.
/// All numeric fields are canonical unsigned decimal.
pub fn parseOperation(text: []const u8) ParseError!history.Operation {
    if (text.len > 96) return error.InvalidFixture;
    var parts = std.mem.splitScalar(u8, text, ',');
    const id = try decimal(u64, parts.next() orelse return error.InvalidFixture);
    const key = try decimal(u8, parts.next() orelse return error.InvalidFixture);
    const kind_text = parts.next() orelse return error.InvalidFixture;
    const kind: history.Kind = if (std.mem.eql(u8, kind_text, "r")) .read
        else if (std.mem.eql(u8, kind_text, "w")) .write
        else return error.InvalidFixture;
    const value_text = parts.next() orelse return error.InvalidFixture;
    const value: ?u8 = if (std.mem.eql(u8, value_text, "-")) null
        else try decimal(u8, value_text);
    const invoked = try decimal(u64, parts.next() orelse return error.InvalidFixture);
    const completed = try decimal(u64, parts.next() orelse return error.InvalidFixture);
    if (parts.next() != null) return error.InvalidFixture;
    const result = history.Operation{ .id = id, .key = key, .kind = kind,
        .value = value, .invoked = invoked, .completed = completed };
    history.validate(&.{result}) catch return error.InvalidFixture;
    return result;
}

fn parseBudget(text: []const u8) ParseError!usize {
    const n = decimal(usize, text) catch return error.InvalidBudget;
    if (n > max_budget) return error.InvalidBudget;
    return n;
}

fn usage() void {
    std.debug.print(
        "tessera-history-study check|prove BUDGET [id,key,r|w,value|-,start,end ...]\n" ++
        "Standalone abstract integer-labelled mathematical fixtures only. Report goes to stderr.\n", .{});
}

pub fn main(init: std.process.Init) !void {
    var args = init.minimal.args.iterate();
    _ = args.skip();
    const command = args.next() orelse {
        usage();
        return error.InvalidFixture;
    };
    if (std.mem.eql(u8, command, "--help")) {
        if (args.next() != null) return error.InvalidFixture;
        usage();
        return;
    }
    const prove = std.mem.eql(u8, command, "prove");
    if (!prove and !std.mem.eql(u8, command, "check")) return error.InvalidFixture;
    const budget = try parseBudget(args.next() orelse return error.InvalidBudget);
    var storage: [history.max_operations]history.Operation = undefined;
    var len: usize = 0;
    while (args.next()) |token| {
        if (len == storage.len) return error.InvalidFixture;
        storage[len] = try parseOperation(token);
        len += 1;
    }
    const ops = storage[0..len];
    try history.validate(ops);
    if (prove) {
        var proof = history.NegativeProof{};
        const result = try history.proveImpossible(ops, budget, &proof);
        var edges: usize = 0;
        if (result.status == .impossible) {
            if (!(try history.verifyNegativeProof(ops, &proof))) return error.VerificationFailed;
            for (proof.nodes[0..proof.length]) |node| edges += node.edge_count;
        } else if (proof.length != 0) return error.VerificationFailed;
        std.debug.print("status={s}\nexpanded={d}\nproof_nodes={d}\nproof_edges={d}\n", .{
            @tagName(result.status), result.expanded, proof.length, edges,
        });
    } else {
        const result = try history.check(ops, budget);
        if (result.status == .valid and !(try history.verifyWitness(ops, result.witness())))
            return error.VerificationFailed;
        std.debug.print("status={s}\nexpanded={d}\nwitness=", .{ @tagName(result.status), result.expanded });
        for (result.witness(), 0..) |id, i| {
            if (i != 0) std.debug.print(",", .{});
            std.debug.print("{d}", .{id});
        }
        std.debug.print("\n", .{});
    }
}

test "parse canonical finite logical fixture operations" {
    const a = try parseOperation("18446744073709551615,7,r,-,0,18446744073709551615");
    try std.testing.expectEqual(@as(u64, std.math.maxInt(u64)), a.id);
    try std.testing.expectEqual(@as(u8, 7), a.key);
    try std.testing.expectEqual(history.Kind.read, a.kind);
    try std.testing.expectEqual(@as(?u8, null), a.value);
    try std.testing.expectEqual(@as(?u8, 255), (try parseOperation("0,0,w,255,1,1")).value);
    try std.testing.expectEqual(@as(usize, 0), try parseBudget("0"));
    try std.testing.expectEqual(@as(usize, max_budget), try parseBudget("100000"));
    try std.testing.expectError(error.InvalidBudget, parseBudget("100001"));
}

test "malformed or noncanonical fixtures reject before search" {
    for ([_][]const u8{
        "", "1,0,r", "1,0,r,-,0,1,", "1,0,x,0,0,1",
        "1,8,r,-,0,1", "1,0,w,-,0,1", "1,0,r,256,0,1",
        "1,0,r,-,2,1", "01,0,r,-,0,1", "+1,0,r,-,0,1",
        "1,0,r,-,0, 1", "18446744073709551616,0,r,-,0,1",
    }) |bad| try std.testing.expectError(error.InvalidFixture, parseOperation(bad));
    try std.testing.expectError(error.InvalidBudget, parseBudget("-1"));
    try std.testing.expectError(error.InvalidBudget, parseBudget("01"));
}
