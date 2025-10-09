const std = @import("std");
const assert = std.debug.assert;

fn eltype(t: type) type {
    return switch (@typeInfo(t)) {
        inline .array, .pointer => |ptr| ptr.child,
        // .@"struct" => @compileError("Tuples not yet supported as distribution types"),
        // .float, .comptime_float, .int, .comptime_int => t,
        else => @compileError("Invalid distribution type"),
    };
}

pub fn pRemaining(dist: anytype) eltype(@TypeOf(dist)) {
    var total: eltype(@TypeOf(dist)) = 0.0;
    for (dist) |p| {
        total += p;
    }
    return 1.0 - total;
}

pub fn pRemainingTotal(dist: anytype, total: eltype(@TypeOf(dist))) eltype(@TypeOf(dist)) {
    var should_wrap = total == 0;
    var remaining = total;
    for (dist) |p| {
        if (should_wrap and p != 0) {
            remaining -%= p;
            should_wrap = false;
        } else {
            remaining -= p;
        }
    }
    return if (should_wrap) 1 else remaining;
}
