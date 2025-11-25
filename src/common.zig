const std = @import("std");
const Allocator = std.mem.Allocator;
const assert = std.debug.assert;

pub fn eltype(t: type) type {
    return switch (@typeInfo(t)) {
        inline .array, .pointer => |ptr| ptr.child,
        // could have other stuff
        else => @compileError("Invalid distribution type"),
    };
}

pub fn as_f32(x: anytype) f32 {
    return @floatFromInt(x);
}

pub fn CacheMap(K: type, V: type, Index: type) type {
    comptime assert(@typeInfo(Index) == .@"enum");
    comptime assert(@typeInfo(V) == .@"struct");
    return struct {
        data: std.ArrayHashMapUnmanaged(K, V, std.array_hash_map.AutoContext(K), false),

        pub const empty: @This() = .{ .data = .empty };

        pub fn deinit(self: *@This(), alloc: Allocator) void {
            self.data.deinit(alloc);
        }

        pub fn add(self: *@This(), alloc: Allocator, key: K) !Index {
            const result = try self.data.getOrPut(alloc, key);
            if (!result.found_existing) result.value_ptr.* = .{};
            return @enumFromInt(result.index);
        }

        pub fn get(self: @This(), index: Index) K {
            return self.data.entries.items(.key)[@intFromEnum(index)];
        }

        pub fn getValue(self: @This(), index: Index) V {
            return self.data.entries.items(.value)[@intFromEnum(index)];
        }

        pub fn getValuePtr(self: @This(), index: Index) *V {
            return &self.data.entries.items(.value)[@intFromEnum(index)];
        }

        pub fn count(self: @This()) usize {
            return self.data.count();
        }

        // this obviously invalidates indexes, use carefully. Meant for use in errdefer.
        pub fn undo(self: *@This(), target_len: usize) void {
            while (self.count() > target_len) {
                _ = self.data.pop();
            }
        }
    };
}

pub fn last(slice: anytype) eltype(@TypeOf(slice)) {
    return slice[slice.len - 1];
}

pub const Stat = enum {
    atk,
    def,
    spa,
    spd,
    spe,

    pub const Modifier = enum(i4) {
        TOO_HIGH = 7,
        TOO_LOW = -7,
        TOO_TOO_LOW = -8,
        _,

        pub fn multiplier(mod: Modifier) f32 {
            switch (mod) {
                .TOO_HIGH, .TOO_LOW, .TOO_TOO_LOW => unreachable,
                else => {},
            }
            return if (mod.int() < 0) 2.0 / (2.0 - as_f32(mod.int())) else (2.0 + as_f32(mod.int())) / 2.0;
        }

        pub fn add(mod: Modifier, b: Modifier) Modifier {
            const output = mod.int() +| b.int();

            return @enumFromInt(std.math.clamp(output, -6, 6));
        }

        fn int(mod: Modifier) i4 {
            return @intFromEnum(mod);
        }
    };

    pub const Modification = struct {
        stat: Stat,
        modifier: Modifier,
    };
};

pub const PokeInt16 = struct {
    x: @Vector(16, f32),

    pub fn mul(self: PokeInt16, y: f32) PokeInt16 {
        return .{ .x = @floor(self.x * @as(@Vector(16, f32), @splat(y))) };
    }

    pub fn as(self: PokeInt16, T: type) [16]T {
        return @as(@Vector(16, T), @intFromFloat(self.x));
    }

    pub fn format(self: PokeInt16, writer: *std.Io.Writer) !void {
        try writer.print(".{{", .{});
        const x: [16]f32 = self.x;
        for (x, 1..) |d, i| {
            try writer.print("{d}", .{d});
            if (i != x.len) {
                try writer.print(", ", .{});
            }
        }
        try writer.print("}}", .{});
    }
};

pub const PokeInt = struct {
    x: f32,

    pub fn init(x: anytype) PokeInt {
        const ti = @typeInfo(@TypeOf(x));
        if (ti == .int or ti == .comptime_int) {
            return .{ .x = @floatFromInt(x) };
        } else return .{ .x = @floor(x) };
    }

    pub fn mul(self: PokeInt, y: f32) PokeInt {
        return .{ .x = @floor(self.x * y) };
    }

    pub fn as(self: PokeInt, T: type) T {
        return @intFromFloat(self.x);
    }

    pub fn distribute(self: PokeInt) PokeInt16 {
        return .{ .x = @floor(attack_distribution * @as(@Vector(16, f32), @splat(self.x))) };
    }
};

const attack_distribution: @Vector(16, f32) = .{ 0.85, 0.86, 0.87, 0.88, 0.89, 0.90, 0.91, 0.92, 0.93, 0.94, 0.95, 0.96, 0.97, 0.98, 0.99, 1.00 };

pub const stats = struct {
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

    pub fn pdf_to_cdf(dist: anytype) bool {
        var acc: eltype(@TypeOf(dist)) = 0;
        for (dist) |*p| {
            acc += p.*;
            p.* = acc;
        }
        if (acc >= 1.0 - std.math.floatEpsAt(eltype(@TypeOf(dist)), 1.0)) {
            dist[dist.len - 1] = 1.0;
            return true;
        }
        return false;
    }
};
