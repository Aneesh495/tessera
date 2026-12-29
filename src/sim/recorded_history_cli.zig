//! Offline synthetic recorded byte-history diagnostic. No file or network I/O.
const std = @import("std");
const recorded = @import("linearizability.zig");
const max_budget: usize = 100_000;
const max_bytes: usize = 64;
const max_ops: usize = 20;

const ParseError = error{InvalidFixture, InvalidBudget};
const Bytes = struct {
    data: [max_bytes]u8 = undefined,
    len: usize = 0,

    fn slice(self: *const Bytes) []const u8 {
        return self.data[0..self.len];
    }
};
const Parsed = struct {
    id: u64,
    client: u32,
    kind: recorded.OpType,
    key: Bytes,
    value: ?Bytes,
    start: u64,
    end: u64,

    fn append(self: *const Parsed, checker: *recorded.LinearizabilityChecker) !void {
        try checker.recordExact(self.id, self.client, self.kind, self.key.slice(),
            if (self.value != null) self.value.?.slice() else null, self.start, self.end);
    }
};

fn decimal(comptime T: type, token: []const u8) ParseError!T {
    if (token.len == 0 or token.len > 20) return error.InvalidFixture;
    if (token.len > 1 and token[0] == '0') return error.InvalidFixture;
    for (token) |ch| if (ch < '0' or ch > '9') return error.InvalidFixture;
    return std.fmt.parseInt(T, token, 10) catch error.InvalidFixture;
}

fn nibble(ch: u8) ParseError!u8 {
    return switch (ch) {
        '0'...'9' => ch - '0',
        'a'...'f' => ch - 'a' + 10,
        else => error.InvalidFixture,
    };
}
fn hex(token: []const u8) ParseError!Bytes {
    if (token.len % 2 != 0 or token.len / 2 > max_bytes) return error.InvalidFixture;
    var out = Bytes{};
    out.len = token.len / 2;
    for (0..out.len) |i| {
        out.data[i] = ((try nibble(token[2*i])) << 4) | try nibble(token[2*i+1]);
    }
    return out;
}

fn parseOperation(token: []const u8) ParseError!Parsed {
    if (token.len > 333) return error.InvalidFixture;
    var fields = std.mem.splitScalar(u8, token, ',');
    const id = try decimal(u64, fields.next() orelse return error.InvalidFixture);
    const client = try decimal(u32, fields.next() orelse return error.InvalidFixture);
    const kind_text = fields.next() orelse return error.InvalidFixture;
    const kind: recorded.OpType = if (std.mem.eql(u8, kind_text, "r")) .read
        else if (std.mem.eql(u8, kind_text, "w")) .write
        else return error.InvalidFixture;
    const key = try hex(fields.next() orelse return error.InvalidFixture);
    const value_text = fields.next() orelse return error.InvalidFixture;
    const value: ?Bytes = if (std.mem.eql(u8, value_text, "-")) null else try hex(value_text);
    const start = try decimal(u64, fields.next() orelse return error.InvalidFixture);
    const end = try decimal(u64, fields.next() orelse return error.InvalidFixture);
    if (fields.next() != null or start > end or (kind == .write and value == null)) return error.InvalidFixture;
    return .{ .id = id, .client = client, .kind = kind, .key = key, .value = value, .start = start, .end = end };
}

fn usage() void {
    std.debug.print("tessera-recorded-history check BUDGET [id,client,r|w,keyhex,valuehex|-,start,end ...]\n" ++
        "tessera-recorded-history replay [id ...] -- [operation ...]\n" ++
        "Offline synthetic completed observations; lower-case hex, empty field = empty bytes, '-' = absent value. Reports on stderr.\n", .{});
}

pub fn main(init: std.process.Init) !void {
    var args = init.minimal.args.iterate();
    _ = args.skip();
    const command = args.next() orelse return error.InvalidFixture;
    if (std.mem.eql(u8, command, "--help")) {
        if (args.next() != null) return error.InvalidFixture;
        usage();
        return;
    }
    const replay = std.mem.eql(u8, command, "replay");
    if (!replay and !std.mem.eql(u8, command, "check")) return error.InvalidFixture;
    var witness: [max_ops]u64 = undefined;
    var witness_len: usize = 0;
    var budget: usize = 0;
    if (replay) {
        var delimiter = false;
        while (args.next()) |token| {
            if (std.mem.eql(u8, token, "--")) {
                delimiter = true;
                break;
            }
            if (witness_len == witness.len) return error.InvalidFixture;
            witness[witness_len] = try decimal(u64, token);
            witness_len += 1;
        }
        if (!delimiter) return error.InvalidFixture;
    } else {
        budget = decimal(usize, args.next() orelse return error.InvalidBudget) catch return error.InvalidBudget;
        if (budget > max_budget) return error.InvalidBudget;
    }
    var checker = recorded.LinearizabilityChecker.init(init.gpa);
    defer checker.deinit();
    while (args.next()) |token| {
        if (checker.history.items.len == max_ops) return error.InvalidFixture;
        const parsed = try parseOperation(token);
        try parsed.append(&checker);
    }
    if (replay) {
        if (!(try checker.verifyDiagnosticWitness(witness[0..witness_len]))) return error.VerificationFailed;
        std.debug.print("verified=true\noperations={d}\n", .{checker.history.items.len});
        return;
    }
    const result = try checker.diagnose(budget);
    if (result.status == .valid and !(try checker.verifyDiagnosticWitness(result.witness())))
        return error.VerificationFailed;
    std.debug.print("status={s}\nexpanded={d}\nwitness=", .{@tagName(result.status), result.expanded});
    for (result.witness(), 0..) |id, index| {
        if (index != 0) std.debug.print(",", .{});
        std.debug.print("{d}", .{id});
    }
    std.debug.print("\n", .{});
}

test "recorded fixture preserves absent versus empty byte fields" {
    const missing = try parseOperation("1,2,r,00,-,0,1");
    const empty = try parseOperation("2,2,w,00,,2,3");
    const bin = try parseOperation("3,2,r,00,ff00,4,5");
    try std.testing.expect(missing.value == null);
    try std.testing.expect(empty.value != null);
    try std.testing.expectEqual(@as(usize, 0), empty.value.?.len);
    try std.testing.expectEqualSlices(u8, &.{255,0}, bin.value.?.slice());
    var checker = recorded.LinearizabilityChecker.init(std.testing.allocator);
    defer checker.deinit();
    try missing.append(&checker);
    try empty.append(&checker);
    try std.testing.expectEqual(recorded.DiagnosticStatus.valid, (try checker.diagnose(2)).status);
}

test "malformed canonical recorded fixtures fail before append" {
    for ([_][]const u8{
        "1,2,w,00,-,0,1", "1,2,r,0,-,0,1", "01,2,r,00,-,0,1",
        "1,2,r,FF,-,0,1", "1,2,r,00,-,2,1", "1,2,r,00,-,0,1,",
        "1,4294967296,r,00,-,0,1", "1,2,x,00,-,0,1",
    }) |token| try std.testing.expectError(error.InvalidFixture, parseOperation(token));
}
