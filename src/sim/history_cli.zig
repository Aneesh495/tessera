//! Native command-line interface for finite mathematical fixtures only.
//! No file, real trace, database, network or clock integration.
const std = @import("std");
const history = @import("abstract_history.zig");
const certificate = @import("history_certificate.zig");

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

fn hexNibble(ch: u8) ParseError!u8 {
    return switch (ch) {
        '0'...'9' => ch - '0',
        'a'...'f' => ch - 'a' + 10,
        else => error.InvalidFixture,
    };
}
fn appendHex(out: *std.ArrayList(u8), allocator: std.mem.Allocator, text: []const u8) !void {
    if (text.len == 0 or text.len % 2 != 0 or
        text.len / 2 > certificate.max_bytes - out.items.len) return error.InvalidFixture;
    var i: usize = 0;
    while (i < text.len) : (i += 2) {
        const high = try hexNibble(text[i]);
        const low = try hexNibble(text[i + 1]);
        try out.append(allocator, (high << 4) | low);
    }
}
fn printCertificate(allocator: std.mem.Allocator, proof: *const history.NegativeProof) !void {
    const bytes = try certificate.encode(allocator, proof);
    defer allocator.free(bytes);
    const hex = try allocator.alloc(u8, bytes.len * 2);
    defer allocator.free(hex);
    const digits = "0123456789abcdef";
    for (bytes, 0..) |value, i| {
        hex[i*2] = digits[value >> 4];
        hex[i*2+1] = digits[value & 15];
    }
    std.debug.print("certificate={s}\n", .{hex});
}

fn usage() void {
    std.debug.print(
        "tessera-history-study check|prove|export BUDGET [id,key,r|w,value|-,start,end ...]\n" ++
        "tessera-history-study verify HEX-CHUNK [HEX-CHUNK ...] -- [fixture operations ...]\n" ++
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
    const export_proof = std.mem.eql(u8, command, "export");
    const verify = std.mem.eql(u8, command, "verify");
    const prove = export_proof or std.mem.eql(u8, command, "prove");
    if (!prove and !verify and !std.mem.eql(u8, command, "check")) return error.InvalidFixture;
    const allocator = init.gpa;
    var proof_bytes: std.ArrayList(u8) = .empty;
    defer proof_bytes.deinit(allocator);
    const budget: usize = if (verify) 0 else try parseBudget(args.next() orelse return error.InvalidBudget);
    if (verify) {
        var delimiter = false;
        while (args.next()) |token| {
            if (std.mem.eql(u8, token, "--")) {
                delimiter = true;
                break;
            }
            try appendHex(&proof_bytes, allocator, token);
        }
        if (!delimiter or proof_bytes.items.len == 0) return error.InvalidFixture;
    }
    var storage: [history.max_operations]history.Operation = undefined;
    var len: usize = 0;
    while (args.next()) |token| {
        if (len == storage.len) return error.InvalidFixture;
        storage[len] = try parseOperation(token);
        len += 1;
    }
    const ops = storage[0..len];
    try history.validate(ops);
    if (verify) {
        var decoded = history.NegativeProof{};
        try certificate.decode(proof_bytes.items, &decoded);
        if (!(try history.verifyNegativeProof(ops, &decoded))) return error.VerificationFailed;
        var edges: usize = 0;
        for (decoded.nodes[0..decoded.length]) |node| edges += node.edge_count;
        std.debug.print("verified=true\nproof_nodes={d}\nproof_edges={d}\n", .{ decoded.length, edges });
    } else if (prove) {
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
        if (export_proof and result.status == .impossible) try printCertificate(allocator, &proof);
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

test "hex chunks are strict canonical lower-case bytes" {
    var out: std.ArrayList(u8) = .empty;
    const a = std.testing.allocator;
    defer out.deinit(a);
    try appendHex(&out, a, "5448");
    try appendHex(&out, a, "5331");
    try std.testing.expectEqualSlices(u8, "THS1", out.items);
    try std.testing.expectError(error.InvalidFixture, appendHex(&out, a, "0"));
    try std.testing.expectError(error.InvalidFixture, appendHex(&out, a, "FF"));
    try std.testing.expectError(error.InvalidFixture, appendHex(&out, a, ""));
}
