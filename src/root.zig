const std = @import("std");

pub const AttackContext = packed struct(u4) {
    stab: bool,
    type: i3,
};

pub const PokeInt16 = struct {
    x: @Vector(16, f32),

    pub fn mul(self: PokeInt16, y: f32) PokeInt16 {
        return .{ .x = @floor(self.x * @as(@Vector(16, f32), @splat(y))) };
    }
    pub fn as(self: PokeInt16, T: type) [16]T {
        return @as(@Vector(16, T), @intFromFloat(self.x));
    }
    pub fn apply(self: PokeInt16, ctx: AttackContext) PokeInt16 {
        var result = self;
        if (ctx.stab) {
            result = result.mul(1.5);
        }
        result = result.mul(@exp2(@as(f32, @floatFromInt(ctx.type))));
        return result;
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
    pub fn apply(self: PokeInt, ctx: BaseDamageContext) PokeInt {
        var result = self;
        if (ctx.spread) {
            result = result.mul(0.75);
        }
        result = switch (ctx.weather) {
            .boosted => result.mul(1.5),
            .weakened => result.mul(0.5),
            .neutral => result,
        };
        if (ctx.crit) {
            result = result.mul(1.5);
        }
        return result;
    }
    pub fn max_dmg(self: PokeInt, ctx: AttackContext) PokeInt {
        var result = self;
        if (ctx.stab) {
            result = result.mul(1.5);
        }
        result = result.mul(@exp2(@as(f32, @floatFromInt(ctx.type))));
        return result;
    }
    pub fn min_dmg(self: PokeInt, ctx: AttackContext) PokeInt {
        return self.mul(0.85).apply(ctx);
    }
    pub fn distribute(self: PokeInt) PokeInt16 {
        return .{ .x = @floor(distribution * @as(@Vector(16, f32), @splat(self.x))) };
    }
};

const distribution: @Vector(16, f32) = .{ 0.85, 0.86, 0.87, 0.88, 0.89, 0.90, 0.91, 0.92, 0.93, 0.94, 0.95, 0.96, 0.97, 0.98, 0.99, 1.00 };

pub const BaseDamageContext = struct {
    spread: bool = false,
    weather: enum { neutral, boosted, weakened } = .neutral,
    crit: bool = false,
};

pub fn base_damage(level: f32, power: f32, a: f32, d: f32, ctx: BaseDamageContext) PokeInt {
    const numerator = PokeInt.init(level * 0.4 + 2).mul(power * a / d);
    // addition my detested
    return PokeInt.init(numerator.x / 50 + 2).apply(ctx);
}

pub fn full_attack(level: f32, power: f32, a: f32, d: f32, base_ctx: BaseDamageContext, atk_ctx: AttackContext) PokeInt16 {
    return base_damage(level, power, a, d, base_ctx).distribute().apply(atk_ctx);
}

fn test_attack(
    correct: [16]f32,
    attack: PokeInt16,
) !void {
    const diff: [16]bool = correct != attack.x;
    var no_diff = true;
    for (diff, 0..) |b, i| {
        if (b) {
            std.debug.print("{d:2} ({d:.2}):\t{d} should be {d}\n", .{ i, distribution[i], attack.as(u16)[i], correct[i] });
            no_diff = false;
        }
    }
    try std.testing.expect(no_diff);
}

// https://calc.pokemonshowdown.com/
test "abomasnow default showdown" {
    const correct: [16]f32 = .{ 127, 129, 130, 132, 133, 135, 136, 138, 139, 141, 142, 144, 145, 147, 148, 150 };
    try test_attack(correct, full_attack(100, 110, 220, 206, .{}, .{ .stab = true, .type = 0 }));
}

// remember no snow, tackle
test "bulbasaur charmander showdown" {
    const correct: [16]f32 = .{ 32, 32, 33, 33, 33, 34, 34, 34, 35, 35, 36, 36, 36, 37, 37, 38 };
    try test_attack(correct, full_attack(100, 40, 134, 122, .{}, .{ .stab = false, .type = 0 }));
}

// https://www.pikalytics.com/calc
test "abomasnow default pikalytics" {
    const correct: [16]f32 = .{ 69, 70, 70, 72, 72, 73, 75, 75, 76, 76, 78, 78, 79, 79, 81, 82 };
    try test_attack(correct, full_attack(50, 110, 158, 105, .{ .spread = true }, .{ .stab = true, .type = 0 }));
}

test "attack printing" {
    const whatever = struct {
        fn test_drain(w: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
            _ = w;
            _ = data;
            _ = splat;
            return std.Io.Writer.Error.WriteFailed;
        }
    };
    var buf: [81]u8 = .{0} ** 81;
    var w: std.Io.Writer = .{ .buffer = &buf, .vtable = &.{ .drain = &whatever.test_drain } };
    // reuse attack from "abomasnow default showdown", this prints `.{ 127, 129, 130, 132, 133, 135, 136, 138, 139, 141, 142, 144, 145, 147, 148, 150 }`
    const abomasnow_default_showdown = full_attack(100, 110, 220, 206, .{}, .{ .stab = true, .type = 0 });
    try w.print("{f}", .{abomasnow_default_showdown});
    try std.testing.expect(buf[80] == '}');
    w.undo(81);

    const abomasnow_default_pikalytics = full_attack(50, 110, 158, 105, .{ .spread = true }, .{ .stab = true, .type = 0 });
    try w.print("{f}", .{abomasnow_default_pikalytics});
    try std.testing.expect(buf[64] == '}');
}
