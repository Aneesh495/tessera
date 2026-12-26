//! Standalone finite abstract register histories for mathematical study.
//! No production storage engine, network, persistence or clock is involved.
const std = @import("std");

pub const max_operations: usize = 20;
pub const max_keys: usize = 8;
pub const Kind = enum { read, write };

/// Integer labels and logical endpoints, not wall-clock or storage data.
/// Null is an absent register; writes must carry a value.
pub const Operation = struct {
    id: u64,
    key: u8,
    kind: Kind,
    value: ?u8,
    invoked: u64,
    completed: u64,
};

pub const Status = enum { valid, impossible, unknown };
pub const Result = struct {
    status: Status,
    expanded: usize,
    order: [max_operations]u64 = @splat(0),
    length: usize = 0,

    pub fn witness(self: *const Result) []const u64 {
        return self.order[0..self.length];
    }
};
pub const InputError = error{ TooManyOperations, DuplicateId, InvalidInterval, InvalidKey, MissingWriteValue };

fn bit(i: usize) u32 {
    return @as(u32, 1) << @as(u5, @intCast(i));
}

/// Strictly earlier completions constrain order; equal endpoints overlap.
pub fn validate(ops: []const Operation) InputError!void {
    if (ops.len > max_operations) return error.TooManyOperations;
    for (ops, 0..) |op, i| {
        if (op.key >= max_keys) return error.InvalidKey;
        if (op.invoked > op.completed) return error.InvalidInterval;
        if (op.kind == .write and op.value == null) return error.MissingWriteValue;
        for (ops[0..i]) |previous| {
            if (previous.id == op.id) return error.DuplicateId;
        }
    }
}

const Registers = [max_keys]?u8;
const Search = struct {
    ops: []const Operation,
    predecessors: [max_operations]u32 = @splat(0),
    order_indices: [max_operations]usize = @splat(0),
    path: [max_operations]u64 = @splat(0),
    expanded: usize = 0,
    budget: usize,

    fn visit(self: *Search, used: u32, depth: usize, registers: Registers) Status {
        if (depth == self.ops.len) return .valid;
        if (self.expanded == self.budget) return .unknown;
        self.expanded += 1;
        for (self.order_indices[0..self.ops.len]) |index| {
            const mask = bit(index);
            if ((used & mask) != 0 or (self.predecessors[index] & ~used) != 0) continue;
            const op = self.ops[index];
            var next = registers;
            switch (op.kind) {
                .read => if (next[op.key] != op.value) continue,
                .write => next[op.key] = op.value,
            }
            self.path[depth] = op.id;
            switch (self.visit(used | mask, depth + 1, next)) {
                .valid => return .valid,
                .unknown => return .unknown,
                .impossible => {},
            }
        }
        return .impossible;
    }
};

/// Search the finite precedence-constrained register model. Budget counts
/// nonterminal search nodes; unknown never asserts impossibility or a witness.
/// The first witness in ascending ID order is deterministic.
pub fn check(ops: []const Operation, budget: usize) InputError!Result {
    try validate(ops);
    var search = Search{ .ops = ops, .budget = budget };
    for (ops, 0..) |op, i| {
        for (ops, 0..) |prior, j| {
            if (prior.completed < op.invoked) search.predecessors[i] |= bit(j);
        }
        var at = i;
        while (at > 0 and ops[search.order_indices[at - 1]].id > op.id) : (at -= 1) {
            search.order_indices[at] = search.order_indices[at - 1];
        }
        search.order_indices[at] = i;
    }
    const status = search.visit(0, 0, @splat(null));
    return .{
        .status = status,
        .expanded = search.expanded,
        .order = if (status == .valid) search.path else @splat(0),
        .length = if (status == .valid) ops.len else 0,
    };
}

fn event(id: u64, key: u8, kind: Kind, value: ?u8, start: u64, end: u64) Operation {
    return .{ .id = id, .key = key, .kind = kind, .value = value, .invoked = start, .completed = end };
}

test "abstract finite history respects strict precedence and equal endpoints" {
    const overlap = [_]Operation{
        event(9, 0, .read, 7, 5, 8),
        event(4, 0, .write, 7, 1, 5),
    };
    const a = try check(&overlap, 100);
    try std.testing.expectEqual(Status.valid, a.status);
    try std.testing.expectEqualSlices(u64, &.{4, 9}, a.witness());
    const impossible = [_]Operation{
        event(1, 0, .read, 7, 1, 2),
        event(2, 0, .write, 7, 3, 4),
    };
    const b = try check(&impossible, 100);
    try std.testing.expectEqual(Status.impossible, b.status);
    try std.testing.expectEqual(@as(usize, 0), b.witness().len);
}

test "abstract history distinguishes absent, zero, invalid, and budget unknown" {
    const ops = [_]Operation{
        event(1, 0, .read, null, 0, 1),
        event(2, 0, .write, 0, 2, 3),
        event(3, 0, .read, 0, 4, 5),
    };
    try std.testing.expectEqual(Status.valid, (try check(&ops, 3)).status);
    const stopped = try check(&ops, 2);
    try std.testing.expectEqual(Status.unknown, stopped.status);
    try std.testing.expectEqual(@as(usize, 2), stopped.expanded);
    try std.testing.expectEqual(@as(usize, 0), stopped.witness().len);
    try std.testing.expectEqual(Status.valid, (try check(&.{}, 0)).status);
    try std.testing.expectError(error.DuplicateId, check(&.{ ops[0], ops[0] }, 10));
    try std.testing.expectError(error.InvalidInterval, check(&.{event(1, 0, .read, null, 2, 1)}, 10));
    try std.testing.expectError(error.InvalidKey, check(&.{event(1, 8, .read, null, 0, 1)}, 10));
    try std.testing.expectError(error.MissingWriteValue, check(&.{event(1, 0, .write, null, 0, 1)}, 10));
}

test "ID tie order and input permutation produce the same abstract witness" {
    const a = event(4, 0, .write, 1, 0, 5);
    const b = event(1, 1, .write, 2, 0, 5);
    const c = event(7, 0, .read, 1, 0, 5);
    const first = try check(&.{ a, b, c }, 100);
    const reversed = try check(&.{ c, b, a }, 100);
    try std.testing.expectEqual(Status.valid, first.status);
    try std.testing.expectEqualSlices(u64, &.{1, 4, 7}, first.witness());
    try std.testing.expectEqualSlices(u64, first.witness(), reversed.witness());
}
