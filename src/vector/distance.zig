const std = @import("std");

pub const Metric = enum(u8) {
    l2 = 1,
    cosine = 2,
    dot_product = 3,
    manhattan = 4,
};

pub const SIMD_WIDTH: usize = 8;
const Vec8f = @Vector(SIMD_WIDTH, f32);

/// Compute Squared Euclidean Distance (L2) using SIMD instructions.
pub fn euclideanDistanceSq(a: []const f32, b: []const f32) f32 {
    std.debug.assert(a.len == b.len);
    var sum: f32 = 0;
    var i: usize = 0;

    // Vectorized SIMD loop
    const simd_len = a.len - (a.len % SIMD_WIDTH);
    while (i < simd_len) : (i += SIMD_WIDTH) {
        const va: Vec8f = a[i..][0..SIMD_WIDTH].*;
        const vb: Vec8f = b[i..][0..SIMD_WIDTH].*;
        const diff = va - vb;
        const diff_sq = diff * diff;
        sum += @reduce(.Add, diff_sq);
    }

    // Scalar tail loop
    while (i < a.len) : (i += 1) {
        const d = a[i] - b[i];
        sum += d * d;
    }

    return sum;
}

/// Compute Euclidean Distance (L2).
pub fn euclideanDistance(a: []const f32, b: []const f32) f32 {
    return @sqrt(euclideanDistanceSq(a, b));
}

/// Compute Dot Product between two vectors using SIMD instructions.
pub fn dotProduct(a: []const f32, b: []const f32) f32 {
    std.debug.assert(a.len == b.len);
    var sum: f32 = 0;
    var i: usize = 0;

    const simd_len = a.len - (a.len % SIMD_WIDTH);
    while (i < simd_len) : (i += SIMD_WIDTH) {
        const va: Vec8f = a[i..][0..SIMD_WIDTH].*;
        const vb: Vec8f = b[i..][0..SIMD_WIDTH].*;
        const prod = va * vb;
        sum += @reduce(.Add, prod);
    }

    while (i < a.len) : (i += 1) {
        sum += a[i] * b[i];
    }

    return sum;
}

/// Compute vector L2 norm (magnitude).
pub fn norm(a: []const f32) f32 {
    return @sqrt(dotProduct(a, a));
}

/// Compute Cosine Distance (1.0 - Cosine Similarity). Range: [0.0, 2.0].
pub fn cosineDistance(a: []const f32, b: []const f32) f32 {
    std.debug.assert(a.len == b.len);
    // Every product of finite binary32 components fits binary64. Accumulate
    // all three quantities together, avoiding absolute norm cutoffs and
    // intermediate binary32 overflow/underflow.
    const Wide = @Vector(SIMD_WIDTH, f64);
    var products: Wide = @splat(0);
    var squares_a: Wide = @splat(0);
    var squares_b: Wide = @splat(0);
    var i: usize = 0;
    const simd_len = a.len - (a.len % SIMD_WIDTH);
    while (i < simd_len) : (i += SIMD_WIDTH) {
        const va: Vec8f = a[i..][0..SIMD_WIDTH].*;
        const vb: Vec8f = b[i..][0..SIMD_WIDTH].*;
        const aw: Wide = @floatCast(va);
        const bw: Wide = @floatCast(vb);
        products += aw * bw;
        squares_a += aw * aw;
        squares_b += bw * bw;
    }
    var dot: f64 = @reduce(.Add, products);
    var aa: f64 = @reduce(.Add, squares_a);
    var bb: f64 = @reduce(.Add, squares_b);
    while (i < a.len) : (i += 1) {
        const x: f64 = a[i];
        const y: f64 = b[i];
        dot += x * y;
        aa += x * x;
        bb += y * y;
    }
    if (aa == 0 or bb == 0) return 1.0;
    const similarity = dot / (@sqrt(aa) * @sqrt(bb));
    const clamped = @min(@as(f64, 1.0), @max(@as(f64, -1.0), similarity));
    return @floatCast(1.0 - clamped);
}

/// Compute Manhattan Distance (L1) using SIMD absolute differences.
pub fn manhattanDistance(a: []const f32, b: []const f32) f32 {
    std.debug.assert(a.len == b.len);
    var sum: f32 = 0;
    var i: usize = 0;

    const simd_len = a.len - (a.len % SIMD_WIDTH);
    while (i < simd_len) : (i += SIMD_WIDTH) {
        const va: Vec8f = a[i..][0..SIMD_WIDTH].*;
        const vb: Vec8f = b[i..][0..SIMD_WIDTH].*;
        const diff = va - vb;
        const abs_diff = @abs(diff);
        sum += @reduce(.Add, abs_diff);
    }

    while (i < a.len) : (i += 1) {
        sum += @abs(a[i] - b[i]);
    }

    return sum;
}

/// Generic distance dispatcher by Metric tag.
pub fn calculateDistance(metric: Metric, a: []const f32, b: []const f32) f32 {
    switch (metric) {
        .l2 => return euclideanDistance(a, b),
        .cosine => return cosineDistance(a, b),
        .dot_product => return -dotProduct(a, b), // Inverted for min-heap sorting
        .manhattan => return manhattanDistance(a, b),
    }
}

test "simd euclidean distance" {
    const a = [_]f32{ 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0 };
    const b = [_]f32{ 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0 };

    // Identical vectors: distance should be 0.0
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), euclideanDistance(&a, &b), 1e-5);

    const c = [_]f32{ 4.0, 6.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0 };
    // Diff is (3^2 + 4^2) = 25 -> sqrt is 5.0
    try std.testing.expectApproxEqAbs(@as(f32, 5.0), euclideanDistance(&a, &c), 1e-5);
}

test "simd cosine distance" {
    const a = [_]f32{ 1.0, 0.0, 0.0 };
    const b = [_]f32{ 0.0, 1.0, 0.0 };
    const c = [_]f32{ 2.0, 0.0, 0.0 };

    // Orthogonal: cosine distance is 1.0
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), cosineDistance(&a, &b), 1e-5);

    // Parallel (collinear): cosine distance is 0.0
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), cosineDistance(&a, &c), 1e-5);
}

test "simd manhattan distance" {
    const a = [_]f32{ 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0 };
    const b = [_]f32{ 2.0, 4.0, 6.0, 8.0, 10.0, 12.0, 14.0, 16.0, 18.0 };
    // Diff is 1 + 2 + 3 + 4 + 5 + 6 + 7 + 8 + 9 = 45.0
    try std.testing.expectApproxEqAbs(@as(f32, 45.0), manhattanDistance(&a, &b), 1e-5);
}


test "cosine of synthetic finite directions is invariant across coefficient scales" {
    const scales = [_]f32{ 1e-30, 1e-20, 1.0, 1e20, 1e30 };
    for (scales) |a_scale| {
        for (scales) |b_scale| {
            const a = [_]f32{ a_scale, a_scale, 0, 0, 0, 0, 0, 0, a_scale };
            const b = [_]f32{ b_scale, b_scale, 0, 0, 0, 0, 0, 0, b_scale };
            const opposite = [_]f32{ -b_scale, -b_scale, 0, 0, 0, 0, 0, 0, -b_scale };
            const orthogonal = [_]f32{ b_scale, -b_scale, 0, 0, 0, 0, 0, 0, 0 };
            try std.testing.expectApproxEqAbs(@as(f32, 0.0), cosineDistance(&a, &b), 1e-6);
            try std.testing.expectApproxEqAbs(@as(f32, 2.0), cosineDistance(&a, &opposite), 1e-6);
            try std.testing.expectApproxEqAbs(@as(f32, 1.0), cosineDistance(&a, &orthogonal), 1e-6);
        }
    }
    const zero = [_]f32{0};
    const one = [_]f32{1};
    try std.testing.expectEqual(@as(f32, 1.0), cosineDistance(&zero, &one));
}
