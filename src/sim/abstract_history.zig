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


/// Independently replay a full returned sequence. Unlike the producer this
/// checks explicit prior operation IDs and scans earlier writes, with no
/// predecessor bitset, recursive branch state or trusted producer data.
pub fn verifyWitness(ops: []const Operation, witness: []const u64) InputError!bool {
    try validate(ops);
    if (witness.len != ops.len) return false;
    var sequence: [max_operations]usize = @splat(0);
    for (witness, 0..) |id, i| {
        var found: ?usize = null;
        for (ops, 0..) |op, j| {
            if (op.id == id) { found = j; break; }
        }
        const index = found orelse return false;
        for (sequence[0..i]) |prior| {
            if (prior == index) return false;
        }
        const current = ops[index];
        for (ops, 0..) |op, j| {
            if (op.completed >= current.invoked) continue;
            var appears = false;
            for (sequence[0..i]) |prior| {
                if (prior == j) { appears = true; break; }
            }
            if (!appears) return false;
        }
        if (current.kind == .read) {
            var actual: ?u8 = null;
            var k = i;
            while (k > 0) {
                k -= 1;
                const prior = ops[sequence[k]];
                if (prior.key == current.key and prior.kind == .write) {
                    actual = prior.value;
                    break;
                }
            }
            if (actual != current.value) return false;
        }
        sequence[i] = index;
    }
    return true;
}

/// Test-only independent permutation oracle. Enumerates full orders and uses
/// the detached verifier; no production pruning, budget, or memo state.
fn permutationOracle(ops: []const Operation, order: []u64, depth: usize) bool {
    if (depth == order.len) return verifyWitness(ops, order) catch false;
    for (depth..order.len) |i| {
        std.mem.swap(u64, &order[depth], &order[i]);
        const valid = permutationOracle(ops, order, depth + 1);
        std.mem.swap(u64, &order[depth], &order[i]);
        if (valid) return true;
    }
    return false;
}

fn smallOp(id: u64, key: u8, action: usize, interval: usize) Operation {
    const value: ?u8 = switch (action) {
        0 => null,
        1, 2 => 0,
        else => 1,
    };
    const start: u64 = switch (interval) { 0 => 0, 1 => 1, else => 3 };
    return event(id, key, if (action < 2) .read else .write, value, start, start + 1);
}

test "detached witness rejects duplicate, incomplete, stale and unrelated IDs" {
    const ops = [_]Operation{
        event(1, 0, .write, 0, 0, 1),
        event(2, 1, .write, 7, 0, 1),
        event(3, 0, .read, 0, 2, 3),
        event(4, 1, .read, 7, 2, 3),
    };
    const result = try check(&ops, 100);
    try std.testing.expect(try verifyWitness(&ops, result.witness()));
    try std.testing.expect(try verifyWitness(&ops, &.{2, 1, 4, 3}));
    try std.testing.expect(!(try verifyWitness(&ops, &.{1, 1, 3, 4})));
    try std.testing.expect(!(try verifyWitness(&ops, &.{1, 2, 3})));
    try std.testing.expect(!(try verifyWitness(&ops, &.{1, 2, 3, 99})));
    try std.testing.expect(!(try verifyWitness(&ops, &.{3, 1, 2, 4})));
    const altered = [_]Operation{ ops[0], ops[1], event(3, 0, .read, null, 2, 3), ops[3] };
    try std.testing.expect(!(try verifyWitness(&altered, &.{1, 2, 3, 4})));
}

test "exhaustive small abstract histories match independent full permutation oracle" {
    var cases: usize = 0;
    var valid_count: usize = 0;
    for (0..1728) |code| {
        var digits = code;
        var ops: [3]Operation = undefined;
        for (&ops, 0..) |*op, i| {
            const choice = digits % 12;
            digits /= 12;
            op.* = smallOp(@intCast(i + 1), @intCast(i % 2), choice % 4, choice / 4);
        }
        var order = [_]u64{1, 2, 3};
        const expected = permutationOracle(&ops, &order, 0);
        const result = try check(&ops, 100);
        try std.testing.expect(result.status != .unknown);
        try std.testing.expectEqual(expected, result.status == .valid);
        if (expected) {
            try std.testing.expect(try verifyWitness(&ops, result.witness()));
            valid_count += 1;
        }
        cases += 1;
    }
    try std.testing.expectEqual(@as(usize, 1728), cases);
    try std.testing.expectEqual(@as(usize, 783), valid_count);
}


pub const CorePolicy = enum { any_operation, preserve_writes };
pub const CoreResult = struct {
    status: Status,
    expanded: usize,
    policy: CorePolicy,
    ids: [max_operations]u64 = @splat(0),
    length: usize = 0,

    pub fn core(self: *const CoreResult) []const u64 {
        return self.ids[0..self.length];
    }
};

fn orderedCopy(ops: []const Operation, out: *[max_operations]Operation) void {
    for (ops, 0..) |op, i| {
        var at = i;
        while (at > 0 and out[at - 1].id > op.id) : (at -= 1) out[at] = out[at - 1];
        out[at] = op;
    }
}

fn removable(op: Operation, policy: CorePolicy) bool {
    return policy == .any_operation or op.kind == .read;
}

fn without(ops: []const Operation, omit: usize, out: *[max_operations]Operation) []Operation {
    var n: usize = 0;
    for (ops, 0..) |op, i| {
        if (i == omit) continue;
        out[n] = op;
        n += 1;
    }
    return out[0..n];
}

/// First verify the original history, then find a deletion-minimal impossible
/// subhistory. A single budget covers the original and every deletion query.
/// Preserve-writes mode avoids explaining a read merely by removing its write.
/// Minimal means no single permitted deletion remains impossible, not minimum
/// cardinality. Unknown or valid carries no core.
pub fn minimalImpossibleCore(ops: []const Operation, budget: usize, policy: CorePolicy) InputError!CoreResult {
    try validate(ops);
    var core_storage: [max_operations]Operation = undefined;
    orderedCopy(ops, &core_storage);
    var length = ops.len;
    const initial = try check(core_storage[0..length], budget);
    var used = initial.expanded;
    if (initial.status != .impossible) return .{ .status = initial.status, .expanded = used, .policy = policy };
    var i: usize = 0;
    while (i < length) {
        if (!removable(core_storage[i], policy)) {
            i += 1;
            continue;
        }
        var trial_storage: [max_operations]Operation = undefined;
        const trial = without(core_storage[0..length], i, &trial_storage);
        const result = try check(trial, budget - used);
        used += result.expanded;
        switch (result.status) {
            .unknown => return .{ .status = .unknown, .expanded = used, .policy = policy },
            .valid => i += 1,
            .impossible => {
                @memcpy(core_storage[0..trial.len], trial);
                length = trial.len;
                i = 0;
            },
        }
    }
    var answer = CoreResult{ .status = .impossible, .expanded = used, .policy = policy, .length = length };
    for (core_storage[0..length], 0..) |op, index| answer.ids[index] = op.id;
    return answer;
}

/// A deliberately small trusted certificate oracle: independently enumerate
/// every order for the original and core, then check every permitted deletion.
/// The smaller bound is separate from the producer and prevents factorial
/// expense on larger input. No production state or search budget is trusted.
pub fn verifySmallImpossibleCore(ops: []const Operation, result: *const CoreResult) InputError!bool {
    try validate(ops);
    if (ops.len > 8 or result.status != .impossible or result.length == 0 or result.length > ops.len) return false;
    var original_ids: [max_operations]u64 = @splat(0);
    for (ops, 0..) |op, i| original_ids[i] = op.id;
    if (permutationOracle(ops, original_ids[0..ops.len], 0)) return false;
    var subset: [max_operations]Operation = undefined;
    for (result.core(), 0..) |id, i| {
        if (i > 0 and result.ids[i-1] >= id) return false;
        var found: ?Operation = null;
        for (ops) |op| {
            if (op.id == id) { found = op; break; }
        }
        subset[i] = found orelse return false;
    }
    if (result.policy == .preserve_writes) {
        for (ops) |op| {
            if (op.kind == .write) {
                var found = false;
                for (result.core()) |id| {
                    if (id == op.id) { found = true; break; }
                }
                if (!found) return false;
            }
        }
    }
    var core_ids = result.ids;
    const core_ops = subset[0..result.length];
    if (permutationOracle(core_ops, core_ids[0..result.length], 0)) return false;
    for (core_ops, 0..) |op, i| {
        if (!removable(op, result.policy)) continue;
        var trial_storage: [max_operations]Operation = undefined;
        const trial = without(core_ops, i, &trial_storage);
        var trial_ids: [max_operations]u64 = @splat(0);
        for (trial, 0..) |entry, j| trial_ids[j] = entry.id;
        if (!permutationOracle(trial, trial_ids[0..trial.len], 0)) return false;
    }
    return true;
}

test "write-preserving core retains context; unrestricted core can differ" {
    const ops = [_]Operation{
        event(4, 1, .read, null, 0, 1),
        event(1, 0, .write, 1, 0, 1),
        event(3, 0, .read, 1, 2, 3),
        event(2, 0, .read, 0, 2, 3),
    };
    const contextual = try minimalImpossibleCore(&ops, 1000, .preserve_writes);
    try std.testing.expectEqual(Status.impossible, contextual.status);
    try std.testing.expectEqualSlices(u64, &.{1, 2}, contextual.core());
    try std.testing.expect(try verifySmallImpossibleCore(&ops, &contextual));
    const unrestricted = try minimalImpossibleCore(&ops, 1000, .any_operation);
    try std.testing.expectEqual(Status.impossible, unrestricted.status);
    try std.testing.expect(try verifySmallImpossibleCore(&ops, &unrestricted));
    var tampered = contextual;
    tampered.ids[0] = 3;
    try std.testing.expect(!(try verifySmallImpossibleCore(&ops, &tampered)));
    tampered = contextual;
    tampered.ids[1] = 3;
    try std.testing.expect(!(try verifySmallImpossibleCore(&ops, &tampered)));
    const exhausted = try minimalImpossibleCore(&ops, 1, .preserve_writes);
    try std.testing.expectEqual(Status.unknown, exhausted.status);
    try std.testing.expectEqual(@as(usize, 0), exhausted.core().len);
    const original_valid = [_]Operation{ event(1, 0, .write, 1, 0, 1), event(2, 0, .read, 1, 2, 3) };
    const valid = try minimalImpossibleCore(&original_valid, 100, .any_operation);
    try std.testing.expectEqual(Status.valid, valid.status);
    try std.testing.expect(!(try verifySmallImpossibleCore(&original_valid, &unrestricted)));
}

test "small finite impossible cores independently verify across all tiny two-operation histories" {
    var count: usize = 0;
    for (0..144) |i| {
        const ops = [_]Operation{
            smallOp(1, 0, (i%12)%4, (i%12)/4),
            smallOp(2, 0, (i/12)%4, (i/12)/4),
        };
        for ([_]CorePolicy{.any_operation, .preserve_writes}) |policy| {
            const result = try minimalImpossibleCore(&ops, 100, policy);
            try std.testing.expect(result.status != .unknown);
            if (result.status == .impossible) {
                try std.testing.expect(try verifySmallImpossibleCore(&ops, &result));
                count += 1;
            }
        }
    }
    try std.testing.expectEqual(@as(usize, 114), count);
}


/// Compose certificates from independent abstract keys. Per-key impossibility
/// excludes every global order; valid local witnesses are combined with all
/// strict real-time edges and independently replayed. An unexpected cycle or
/// exhausted local search is reported as unknown, never a false impossibility.
/// The single budget counts local nonterminal searches. Assembly is bounded
/// by the fixed history size and does not use the storage engine.
pub fn checkByKey(ops: []const Operation, budget: usize) InputError!Result {
    try validate(ops);
    var predecessors: [max_operations]u32 = @splat(0);
    for (ops, 0..) |op,i| {
        for (ops, 0..) |other,j| {
            if (other.completed < op.invoked) predecessors[i] |= bit(j);
        }
    }
    var used_budget: usize = 0;
    for (0..max_keys) |key| {
        var local: [max_operations]Operation = undefined;
        var count: usize = 0;
        for (ops) |op| {
            if (op.key == key) {
                local[count] = op;
                count += 1;
            }
        }
        if (count == 0) continue;
        const verdict = try check(local[0..count], budget - used_budget);
        used_budget += verdict.expanded;
        switch (verdict.status) {
            .unknown => return .{ .status = .unknown, .expanded = used_budget },
            .impossible => return .{ .status = .impossible, .expanded = used_budget },
            .valid => {},
        }
        var predecessor: ?usize = null;
        for (verdict.witness()) |id| {
            var found: ?usize = null;
            for (ops, 0..) |op,i| {
                if (op.id == id) { found = i; break; }
            }
            const index = found orelse return .{ .status = .unknown, .expanded = used_budget };
            if (predecessor) |prior| predecessors[index] |= bit(prior);
            predecessor = index;
        }
    }
    var used: u32 = 0;
    var result = Result{ .status = .valid, .expanded = used_budget, .length = ops.len };
    for (0..ops.len) |position| {
        var best: ?usize = null;
        for (ops, 0..) |op,i| {
            if ((used & bit(i)) != 0 or (predecessors[i] & ~used) != 0) continue;
            if (best == null or op.id < ops[best.?].id) best = i;
        }
        const index = best orelse return .{ .status = .unknown, .expanded = used_budget };
        result.order[position] = ops[index].id;
        used |= bit(index);
    }
    if (!(try verifyWitness(ops, result.witness()))) return .{ .status = .unknown, .expanded = used_budget };
    return result;
}

test "independent key proofs compose under cross-key real-time precedence" {
    const ops = [_]Operation{
        event(4, 1, .read, 2, 5, 7),
        event(1, 0, .write, 1, 0, 2),
        event(3, 1, .write, 2, 3, 6),
        event(2, 0, .read, 1, 1, 4),
    };
    const result = try checkByKey(&ops, 100);
    try std.testing.expectEqual(Status.valid, result.status);
    try std.testing.expect(try verifyWitness(&ops, result.witness()));
    try std.testing.expectEqual((try check(&ops, 100)).status, result.status);
    try std.testing.expectEqual(Status.unknown, (try checkByKey(&ops, 0)).status);
}

test "key decomposition matches the complete mathematical oracle on every tiny history" {
    for (0..1728) |code| {
        var digits = code;
        var ops: [3]Operation = undefined;
        for (&ops, 0..) |*op, i| {
            const choice = digits % 12;
            digits /= 12;
            op.* = smallOp(@intCast(i + 1), @intCast(i % 2), choice % 4, choice / 4);
        }
        var order = [_]u64{1, 2, 3};
        const expected = permutationOracle(&ops, &order, 0);
        const result = try checkByKey(&ops, 100);
        try std.testing.expect(result.status != .unknown);
        try std.testing.expectEqual(expected, result.status == .valid);
        if (expected) try std.testing.expect(try verifyWitness(&ops, result.witness()));
    }
}

test "independent impossible key avoids an unrelated factorial search" {
    const ops = [_]Operation{
        event(1, 0, .write, 1, 0, 4),
        event(2, 1, .write, 1, 0, 4),
        event(3, 2, .write, 1, 0, 4),
        event(4, 3, .write, 1, 0, 4),
        event(5, 4, .write, 1, 0, 4),
        event(6, 5, .write, 1, 0, 4),
        event(7, 6, .write, 1, 0, 4),
        event(8, 0, .read, 0, 0, 4),
    };
    const global = try check(&ops, 40);
    try std.testing.expectEqual(Status.unknown, global.status);
    const local = try checkByKey(&ops, 40);
    try std.testing.expectEqual(Status.impossible, local.status);
    try std.testing.expectEqual(@as(usize, 2), local.expanded);
    try std.testing.expectEqual(@as(usize, 0), local.witness().len);
}


/// A bounded detached negative proof, containing only finite abstract states.
/// Nodes are in postorder; every edge refers to a strictly earlier node.
/// There is no certificate on valid or unknown results.
pub const max_proof_nodes: usize = 1024;
pub const ProofEdge = struct { operation_id: u64 = 0, child: usize = 0 };
pub const ProofNode = struct {
    used: u32,
    registers: Registers,
    edges: [max_operations]ProofEdge = @splat(.{}),
    edge_count: usize = 0,
};
pub const NegativeProof = struct {
    nodes: [max_proof_nodes]ProofNode = undefined,
    length: usize = 0,
    root: usize = 0,
};
pub const NegativeResult = struct { status: Status, expanded: usize };

const NodeResult = struct { status: Status, node: usize = 0 };
const ProofSearch = struct {
    ops: []const Operation,
    proof: *NegativeProof,
    budget: usize,
    full_mask: u32,
    predecessors: [max_operations]u32 = @splat(0),
    expanded: usize = 0,

    fn visit(self: *ProofSearch, used: u32, registers: Registers) NodeResult {
        if (used == self.full_mask) return .{ .status = .valid };
        // Only completed impossible nodes enter the memo table.
        for (self.proof.nodes[0..self.proof.length], 0..) |node, i| {
            if (node.used == used and std.meta.eql(node.registers, registers))
                return .{ .status = .impossible, .node = i };
        }
        if (self.expanded == self.budget or self.proof.length == max_proof_nodes)
            return .{ .status = .unknown };
        self.expanded += 1;
        var node = ProofNode{ .used = used, .registers = registers };
        for (self.ops, 0..) |op, i| {
            if ((used & bit(i)) != 0 or (self.predecessors[i] & ~used) != 0) continue;
            var next = registers;
            switch (op.kind) {
                .read => if (next[op.key] != op.value) continue,
                .write => next[op.key] = op.value,
            }
            const child = self.visit(used | bit(i), next);
            switch (child.status) {
                .valid, .unknown => return child,
                .impossible => {
                    node.edges[node.edge_count] = .{ .operation_id = op.id, .child = child.node };
                    node.edge_count += 1;
                },
            }
        }
        if (self.proof.length == max_proof_nodes) return .{ .status = .unknown };
        const index = self.proof.length;
        self.proof.nodes[index] = node;
        self.proof.length += 1;
        return .{ .status = .impossible, .node = index };
    }
};

pub fn proveImpossible(ops: []const Operation, budget: usize, proof: *NegativeProof) InputError!NegativeResult {
    proof.length = 0;
    proof.root = 0;
    try validate(ops);
    var search = ProofSearch{ .ops = ops, .proof = proof, .budget = budget, .full_mask = 0 };
    for (ops, 0..) |op, i| {
        search.full_mask |= bit(i);
        for (ops, 0..) |prior,j| {
            if (prior.completed < op.invoked) search.predecessors[i] |= bit(j);
        }
    }
    const result = search.visit(0, @splat(null));
    if (result.status == .impossible) proof.root = result.node else proof.length = 0;
    return .{ .status = result.status, .expanded = search.expanded };
}

/// Verify the negative DAG without calling the producer. Recompute every
/// enabled transition directly from original endpoints and abstract values.
/// Require exact edge coverage, strict postorder, consistent child states,
/// unique identities, root initial state, and no unreachable evidence.
pub fn verifyNegativeProof(ops: []const Operation, proof: *const NegativeProof) InputError!bool {
    try validate(ops);
    if (proof.length == 0 or proof.length > max_proof_nodes or proof.root != proof.length - 1) return false;
    var full_mask: u32 = 0;
    for (ops, 0..) |_,i| full_mask |= bit(i);
    const root = proof.nodes[proof.root];
    if (root.used != 0 or !std.meta.eql(root.registers, @as(Registers, @splat(null)))) return false;
    var reached: [max_proof_nodes]bool = @splat(false);
    reached[proof.root] = true;
    var remaining = proof.length;
    while (remaining > 0) {
        remaining -= 1;
        const node = proof.nodes[remaining];
        if (!reached[remaining] or node.used == full_mask or (node.used & ~full_mask) != 0 or
            node.edge_count > ops.len) return false;
        for (proof.nodes[0..remaining]) |prior| {
            if (prior.used == node.used and std.meta.eql(prior.registers, node.registers)) return false;
        }
        var required: u32 = 0;
        for (ops, 0..) |op,i| {
            if ((node.used & bit(i)) != 0) continue;
            var eligible = true;
            for (ops, 0..) |other,j| {
                if ((node.used & bit(j)) == 0 and other.completed < op.invoked) {
                    eligible = false;
                    break;
                }
            }
            if (!eligible) continue;
            if (op.kind == .read and node.registers[op.key] != op.value) continue;
            required |= bit(i);
        }
        var covered: u32 = 0;
        for (node.edges[0..node.edge_count]) |edge| {
            var found: ?usize = null;
            for (ops, 0..) |op,i| {
                if (op.id == edge.operation_id) { found = i; break; }
            }
            const index = found orelse return false;
            const mask = bit(index);
            if ((required & mask) == 0 or (covered & mask) != 0 or edge.child >= remaining) return false;
            covered |= mask;
            const op = ops[index];
            var expected = node.registers;
            if (op.kind == .write) expected[op.key] = op.value;
            const child = proof.nodes[edge.child];
            if (child.used != (node.used | mask) or !std.meta.eql(child.registers, expected)) return false;
            reached[edge.child] = true;
        }
        if (covered != required) return false;
    }
    return true;
}

test "negative proof covers every enabled edge and rejects tampering and partial results" {
    const ops = [_]Operation{
        event(1,0,.write,1,0,4), event(2,0,.read,0,0,4),
        event(3,1,.write,2,0,4),
    };
    var proof = NegativeProof{};
    const result = try proveImpossible(&ops, 100, &proof);
    try std.testing.expectEqual(Status.impossible, result.status);
    try std.testing.expect(try verifyNegativeProof(&ops, &proof));
    var bad = proof;
    bad.nodes[bad.root].edge_count -= 1;
    try std.testing.expect(!(try verifyNegativeProof(&ops, &bad)));
    bad = proof;
    bad.nodes[bad.root].edges[0].child = bad.root;
    try std.testing.expect(!(try verifyNegativeProof(&ops, &bad)));
    bad = proof;
    bad.nodes[bad.root].registers[0] = 1;
    try std.testing.expect(!(try verifyNegativeProof(&ops, &bad)));
    try std.testing.expectEqual(Status.unknown, (try proveImpossible(&ops, 1, &proof)).status);
    try std.testing.expectEqual(@as(usize,0), proof.length);
    try std.testing.expectEqual(Status.valid, (try proveImpossible(&.{ops[0]}, 100, &proof)).status);
    try std.testing.expectEqual(@as(usize,0), proof.length);
}

test "all tiny negative proof results agree with independent full permutation oracle" {
    var proof = NegativeProof{};
    var impossible_count: usize = 0;
    for (0..1728) |code| {
        var digits = code;
        var ops: [3]Operation = undefined;
        for (&ops, 0..) |*op,i| {
            const choice = digits % 12;
            digits /= 12;
            op.* = smallOp(@intCast(i+1), @intCast(i%2), choice%4, choice/4);
        }
        var order = [_]u64{1,2,3};
        const expected = permutationOracle(&ops, &order, 0);
        const result = try proveImpossible(&ops, 100, &proof);
        try std.testing.expectEqual(if (expected) Status.valid else Status.impossible, result.status);
        if (!expected) {
            try std.testing.expect(try verifyNegativeProof(&ops, &proof));
            impossible_count += 1;
        } else try std.testing.expectEqual(@as(usize,0), proof.length);
    }
    try std.testing.expectEqual(@as(usize,945), impossible_count);
}


fn overlappingWrites(count: usize, out: *[max_operations]Operation) []Operation {
    for (0..count) |i| {
        out[i] = event(@intCast(i + 1), @intCast(i % max_keys), .write, 1, 0, 5);
    }
    out[count] = event(@intCast(count + 1), 0, .read, 0, 0, 5);
    return out[0..count+1];
}

test "negative proof resource envelope follows independent subset combinatorics" {
    var storage: [max_operations]Operation = undefined;
    var proof = NegativeProof{};
    // All writes overlap and assign the same value. Every subset of writes
    // is reachable; the never-written value-zero read is always disabled.
    // Hence there are exactly 2^w impossible states and w*2^(w-1) edges.
    for ([_]usize{9,10}) |writes| {
        const ops = overlappingWrites(writes, &storage);
        const nodes = @as(usize,1) << @intCast(writes);
        const result = try proveImpossible(ops, nodes, &proof);
        try std.testing.expectEqual(Status.impossible,result.status);
        try std.testing.expectEqual(nodes,result.expanded);
        try std.testing.expectEqual(nodes,proof.length);
        try std.testing.expect(try verifyNegativeProof(ops,&proof));
        var edges: usize = 0;
        for (proof.nodes[0..proof.length]) |node| edges += node.edge_count;
        try std.testing.expectEqual(writes*(nodes/2),edges);
        try std.testing.expectEqual(Status.unknown,(try proveImpossible(ops,nodes-1,&proof)).status);
        try std.testing.expectEqual(@as(usize,0),proof.length);
    }
    const over = overlappingWrites(11, &storage);
    try std.testing.expectEqual(Status.unknown, (try proveImpossible(over,5000,&proof)).status);
    try std.testing.expectEqual(@as(usize,0),proof.length);
}
