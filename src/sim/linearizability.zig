const std = @import("std");
const abstract = @import("abstract_history.zig");

pub const Observation = enum { legacy, present, absent };
pub const DiagnosticResult = abstract.Result;
pub const DiagnosticStatus = abstract.Status;

pub const OpType = enum {
    read,
    write,
};

/// An operation executed against the key-value register during concurrent testing.
pub const Operation = struct {
    id: u64,
    client_id: u32,
    op_type: OpType,
    key: []const u8,
    value: []const u8, // For write: written value; for read: observed value
    observation: Observation = .legacy,
    invoke_time: u64,
    return_time: u64,
};

pub const CheckResult = struct {
    is_linearizable: bool,
    violation_op_id: ?u64 = null,
};

/// Register state model used to verify sequential validity.
pub const RegisterModel = struct {
    state: std.StringHashMap([]const u8),
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator) RegisterModel {
        return .{
            .state = std.StringHashMap([]const u8).init(allocator),
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *RegisterModel) void {
        self.state.deinit();
    }

    pub fn clone(self: *RegisterModel) !RegisterModel {
        var copy = RegisterModel.init(self.allocator);
        errdefer copy.deinit();
        var it = self.state.iterator();
        while (it.next()) |entry| {
            try copy.state.put(entry.key_ptr.*, entry.value_ptr.*);
        }
        return copy;
    }

    /// Check if step is valid against current state. If valid, applies the step.
    pub fn step(self: *RegisterModel, op: Operation) bool {
        return self.stepChecked(op) catch false;
    }

    fn stepChecked(self: *RegisterModel, op: Operation) !bool {
        switch (op.op_type) {
            .read => {
                const current = self.state.get(op.key);
                return switch (op.observation) {
                    .legacy => std.mem.eql(u8, current orelse "", op.value),
                    .present => if (current) |value| std.mem.eql(u8, value, op.value) else false,
                    .absent => current == null,
                };
            },
            .write => {
                try self.state.put(op.key, op.value);
                return true;
            },
        }
    }
};

/// Deterministic history checker verifying linearizability of concurrent executions
/// using the Wing & Gong / Porcupine state-space exploration algorithm.
pub const LinearizabilityChecker = struct {
    allocator: std.mem.Allocator,
    history: std.ArrayList(Operation),

    pub fn init(allocator: std.mem.Allocator) LinearizabilityChecker {
        return .{
            .allocator = allocator,
            .history = std.ArrayList(Operation).empty,
        };
    }

    pub fn deinit(self: *LinearizabilityChecker) void {
        for (self.history.items) |op| {
            self.allocator.free(op.key);
            self.allocator.free(op.value);
        }
        self.history.deinit(self.allocator);
        self.* = undefined;
    }

    /// Record completed operation with real-time timestamps.
    pub fn record(
        self: *LinearizabilityChecker,
        id: u64,
        client_id: u32,
        op_type: OpType,
        key: []const u8,
        value: []const u8,
        invoke_time: u64,
        return_time: u64,
    ) !void {
        return self.recordObservation(id, client_id, op_type, key, value, .legacy, invoke_time, return_time);
    }

    /// Record a precise observation: null means absent, not an empty value.
    /// The legacy record method retains its historic empty-read convention.
    pub fn recordExact(
        self: *LinearizabilityChecker,
        id: u64,
        client_id: u32,
        op_type: OpType,
        key: []const u8,
        value: ?[]const u8,
        invoke_time: u64,
        return_time: u64,
    ) !void {
        if (op_type == .write and value == null) return error.MissingWriteValue;
        return self.recordObservation(id, client_id, op_type, key, value orelse "", if (value == null) .absent else .present, invoke_time, return_time);
    }

    fn recordObservation(
        self: *LinearizabilityChecker,
        id: u64,
        client_id: u32,
        op_type: OpType,
        key: []const u8,
        value: []const u8,
        observation: Observation,
        invoke_time: u64,
        return_time: u64,
    ) !void {
        if (invoke_time > return_time) return error.InvalidInterval;
        for (self.history.items) |prior| {
            if (prior.id == id) return error.DuplicateId;
        }
        const k = try self.allocator.dupe(u8, key);
        errdefer self.allocator.free(k);
        const v = try self.allocator.dupe(u8, value);
        errdefer self.allocator.free(v);
        try self.history.append(self.allocator, .{
            .id = id,
            .client_id = client_id,
            .op_type = op_type,
            .key = k,
            .value = v,
            .observation = observation,
            .invoke_time = invoke_time,
            .return_time = return_time,
        });
    }

    const Mapping = struct {
        ops: [abstract.max_operations]abstract.Operation = undefined,
        length: usize = 0,
    };

    fn symbol(labels: [][]const u8, count: *usize, value: []const u8) !u8 {
        for (labels[0..count.*], 0..) |label, index| {
            if (std.mem.eql(u8, label, value)) return @intCast(index);
        }
        if (count.* == labels.len) return error.TooManySymbols;
        const index = count.*;
        labels[index] = value;
        count.* += 1;
        return @intCast(index);
    }

    /// Intern only by byte equality. IDs and timestamps are never relabeled.
    /// No ambiguous legacy empty read is silently interpreted as absent.
    fn mapExact(self: *const LinearizabilityChecker) !Mapping {
        if (self.history.items.len > abstract.max_operations) return error.TooManyOperations;
        var mapped = Mapping{};
        var keys: [abstract.max_keys][]const u8 = undefined;
        var values: [abstract.max_operations][]const u8 = undefined;
        var key_count: usize = 0;
        var value_count: usize = 0;
        for (self.history.items) |op| {
            if (op.op_type == .read and op.observation == .legacy and op.value.len == 0)
                return error.AmbiguousLegacyRead;
            const key = try symbol(&keys, &key_count, op.key);
            const value: ?u8 = if (op.observation == .absent) null else try symbol(&values, &value_count, op.value);
            mapped.ops[mapped.length] = .{
                .id = op.id,
                .key = key,
                .kind = switch (op.op_type) { .read => .read, .write => .write },
                .value = value,
                .invoked = op.invoke_time,
                .completed = op.return_time,
            };
            mapped.length += 1;
        }
        return mapped;
    }

    /// Bounded exact diagnostic for completed recorded operations. A budget
    /// exhaustion is unknown, never a violation; the witness uses original IDs.
    pub fn diagnose(self: *const LinearizabilityChecker, budget: usize) !DiagnosticResult {
        const mapped = try self.mapExact();
        return abstract.check(mapped.ops[0..mapped.length], budget);
    }

    /// Independently replay a proposed complete sequence against this recording.
    pub fn verifyDiagnosticWitness(self: *const LinearizabilityChecker, witness: []const u64) !bool {
        const mapped = try self.mapExact();
        return abstract.verifyWitness(mapped.ops[0..mapped.length], witness);
    }

    /// Verify whether the entire recorded history is linearizable.
    pub fn verify(self: *LinearizabilityChecker) !CheckResult {
        const n = self.history.items.len;
        if (n == 0) return .{ .is_linearizable = true };

        const matched = try self.allocator.alloc(bool, n);
        defer self.allocator.free(matched);
        @memset(matched, false);

        var model = RegisterModel.init(self.allocator);
        defer model.deinit();

        const success = try self.searchLinearization(&model, matched, 0);
        return .{
            .is_linearizable = success,
            .violation_op_id = if (success) null else self.history.items[n - 1].id,
        };
    }

    fn searchLinearization(
        self: *LinearizabilityChecker,
        model: *RegisterModel,
        matched: []bool,
        linearized_count: usize,
    ) !bool {
        const total = self.history.items.len;
        if (linearized_count == total) return true;

        // Find minimal return time among unmatched operations
        var min_unmatched_return: u64 = std.math.maxInt(u64);
        for (self.history.items, 0..) |op, i| {
            if (!matched[i] and op.return_time < min_unmatched_return) {
                min_unmatched_return = op.return_time;
            }
        }

        // Candidate operations for the next step must have invoke_time <= min_unmatched_return
        for (self.history.items, 0..) |op, i| {
            if (matched[i]) continue;
            if (op.invoke_time > min_unmatched_return) continue;

            // Try applying this operation
            var model_snapshot = try model.clone();
            defer model_snapshot.deinit();

            if (try model_snapshot.stepChecked(op)) {
                matched[i] = true;
                const path_valid = try self.searchLinearization(&model_snapshot, matched, linearized_count + 1);
                if (path_valid) return true;
                matched[i] = false;
            }
        }

        return false;
    }
};

test "linearizability valid concurrent execution" {
    const allocator = std.testing.allocator;
    var checker = LinearizabilityChecker.init(allocator);
    defer checker.deinit();

    // Client 1: Write "k", "v1" from [10, 50]
    try checker.record(1, 1, .write, "k", "v1", 10, 50);

    // Client 2: Read "k", "v1" from [30, 70] (overlaps with write)
    try checker.record(2, 2, .read, "k", "v1", 30, 70);

    // Client 3: Read "k", "v1" from [80, 100] (strictly after write)
    try checker.record(3, 3, .read, "k", "v1", 80, 100);

    const res = try checker.verify();
    try std.testing.expect(res.is_linearizable);
}

test "linearizability stale read violation detection" {
    const allocator = std.testing.allocator;
    var checker = LinearizabilityChecker.init(allocator);
    defer checker.deinit();

    // Client 1 writes "v1" [10, 20]
    try checker.record(1, 1, .write, "k", "v1", 10, 20);

    // Client 2 writes "v2" [30, 40] (strictly after v1)
    try checker.record(2, 2, .write, "k", "v2", 30, 40);

    // Client 3 reads stale "v1" [50, 60] (strictly after v2 finished!)
    try checker.record(3, 3, .read, "k", "v1", 50, 60);

    const res = try checker.verify();
    // Must flag violation because read occurred strictly after v2 was committed
    try std.testing.expect(!res.is_linearizable);
}

test "recorder rejects duplicate identities without modifying history" {
    var checker = LinearizabilityChecker.init(std.testing.allocator);
    defer checker.deinit();
    try checker.record(7, 1, .write, "k", "value", 1, 2);
    try std.testing.expectError(error.DuplicateId, checker.record(7, 2, .read, "k", "value", 3, 4));
    try std.testing.expectEqual(@as(usize, 1), checker.history.items.len);
    try checker.record(8, 2, .read, "k", "value", 3, 4);
    try std.testing.expect((try checker.verify()).is_linearizable);
}

test "recorder rejects reversed endpoints but accepts equal endpoints" {
    var checker = LinearizabilityChecker.init(std.testing.allocator);
    defer checker.deinit();
    try std.testing.expectError(error.InvalidInterval, checker.record(1, 1, .write, "k", "v", 4, 3));
    try std.testing.expectEqual(@as(usize, 0), checker.history.items.len);
    try checker.record(1, 1, .write, "k", "v", 4, 4);
    try checker.record(2, 2, .read, "k", "v", 4, 4);
    try std.testing.expect((try checker.verify()).is_linearizable);
}

test "exact recorded observations distinguish missing, empty, and nonempty bytes" {
    var checker = LinearizabilityChecker.init(std.testing.allocator);
    defer checker.deinit();
    try checker.recordExact(9, 1, .read, "key", null, 0, 1);
    try checker.recordExact(4, 2, .write, "key", "", 2, 3);
    try checker.recordExact(7, 1, .read, "key", "", 4, 5);
    const result = try checker.diagnose(3);
    try std.testing.expectEqual(DiagnosticStatus.valid, result.status);
    try std.testing.expectEqualSlices(u64, &.{9, 4, 7}, result.witness());
    try std.testing.expect(try checker.verifyDiagnosticWitness(result.witness()));
    try std.testing.expect(!(try checker.verifyDiagnosticWitness(&.{4, 9, 7})));
    try std.testing.expect((try checker.verify()).is_linearizable);
    const limited = try checker.diagnose(2);
    try std.testing.expectEqual(DiagnosticStatus.unknown, limited.status);
    try std.testing.expectEqual(@as(usize, 0), limited.witness().len);
    try checker.recordExact(8, 2, .read, "key", null, 6, 7);
    try std.testing.expectEqual(DiagnosticStatus.impossible, (try checker.diagnose(20)).status);
    try std.testing.expect(!(try checker.verify()).is_linearizable);
}

test "bounded diagnostic is independent of record order and byte label aliases" {
    const allocator = std.testing.allocator;
    var a = LinearizabilityChecker.init(allocator);
    defer a.deinit();
    var b = LinearizabilityChecker.init(allocator);
    defer b.deinit();
    try a.recordExact(8, 1, .read, "ab", "same", 0, 5);
    try a.recordExact(3, 2, .write, "ab", "same", 0, 5);
    try a.recordExact(1, 3, .write, "a", "same", 0, 5);
    try b.recordExact(1, 3, .write, "a", "same", 0, 5);
    try b.recordExact(3, 2, .write, "ab", "same", 0, 5);
    try b.recordExact(8, 1, .read, "ab", "same", 0, 5);
    const first = try a.diagnose(100);
    const other = try b.diagnose(100);
    try std.testing.expectEqual(DiagnosticStatus.valid, first.status);
    try std.testing.expectEqualSlices(u64, &.{1, 3, 8}, first.witness());
    try std.testing.expectEqualSlices(u64, first.witness(), other.witness());
    try std.testing.expect(try b.verifyDiagnosticWitness(first.witness()));
}

test "bounded diagnostic rejects ambiguous legacy observations and missing writes" {
    var checker = LinearizabilityChecker.init(std.testing.allocator);
    defer checker.deinit();
    try std.testing.expectError(error.MissingWriteValue, checker.recordExact(1, 1, .write, "k", null, 0, 1));
    try checker.record(1, 1, .read, "k", "", 0, 1);
    try std.testing.expect((try checker.verify()).is_linearizable);
    try std.testing.expectError(error.AmbiguousLegacyRead, checker.diagnose(100));
    try std.testing.expectError(error.AmbiguousLegacyRead, checker.verifyDiagnosticWitness(&.{1}));
}

test "recorded byte histories agree with independent recursive model on 1728 cases" {
    var valid_count: usize = 0;
    for (0..1728) |code| {
        var checker = LinearizabilityChecker.init(std.testing.allocator);
        defer checker.deinit();
        var digits = code;
        for (0..3) |index| {
            const choice = digits % 12;
            digits /= 12;
            const action = choice % 4;
            const start: u64 = switch (choice / 4) { 0 => 0, 1 => 1, else => 3 };
            const value: ?[]const u8 = switch (action) { 0 => null, 1, 2 => "", else => "different" };
            try checker.recordExact(@intCast(index + 1), 1, if (action < 2) .read else .write,
                if (index % 2 == 0) "left" else "right", value, start, start + 1);
        }
        const reference = try checker.verify();
        const result = try checker.diagnose(100);
        try std.testing.expect(result.status != .unknown);
        try std.testing.expectEqual(reference.is_linearizable, result.status == .valid);
        if (result.status == .valid) {
            valid_count += 1;
            try std.testing.expect(try checker.verifyDiagnosticWitness(result.witness()));
        }
    }
    try std.testing.expectEqual(@as(usize, 783), valid_count);
}

test "recorded diagnostic enforces finite operation and key limits" {
    var checker = LinearizabilityChecker.init(std.testing.allocator);
    defer checker.deinit();
    const keys = [_][]const u8{"a","b","c","d","e","f","g","h","i"};
    for (keys, 0..) |key, index| {
        try checker.recordExact(@intCast(index + 1), 1, .write, key, "v", 0, 1);
    }
    try std.testing.expectError(error.TooManySymbols, checker.diagnose(100));
    var large = LinearizabilityChecker.init(std.testing.allocator);
    defer large.deinit();
    for (0..abstract.max_operations + 1) |index| {
        try large.recordExact(@intCast(index + 1), 1, .write, "k", "v", 0, 1);
    }
    try std.testing.expectError(error.TooManyOperations, large.diagnose(100));
}

fn exerciseRecorderAllocations(allocator: std.mem.Allocator) !void {
    var checker = LinearizabilityChecker.init(allocator);
    defer checker.deinit();
    try checker.recordExact(1, 1, .write, "key", "v", 0, 1);
    try checker.recordExact(2, 2, .read, "key", "v", 2, 3);
    try std.testing.expect((try checker.verify()).is_linearizable);
    try std.testing.expectEqual(DiagnosticStatus.valid, (try checker.diagnose(8)).status);
}

test "recording and verification either succeed or propagate allocation failure" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, exerciseRecorderAllocations, .{});
}
