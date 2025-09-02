const std = @import("std");

pub const PokeInt16 = struct {
    x: @Vector(16, f32),

    pub fn mul(self: *PokeInt16, y: f32) void {
        self.x = @floor(self.x * @as(@Vector(16, f32), @splat(y)));
    }
    pub fn as(self: *const PokeInt16, T: type) [16]T {
        return @as(@Vector(16, T), @intFromFloat(self.x));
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
    pub fn set(self: *PokeInt, x: f32) void {
        self.x = @floor(x);
    }
    pub fn mul(self: *PokeInt, y: f32) void {
        self.x = @floor(self.x * y);
    }
    pub fn mul_new(self: *const PokeInt, y: f32) PokeInt {
        return .{ .x = @floor(self.x * y) };
    }
    pub fn as(self: *const PokeInt, T: type) T {
        return @intFromFloat(self.x);
    }
    pub fn distribute(self: *const PokeInt) PokeInt16 {
        return .{ .x = @floor(distribution * @as(@Vector(16, f32), @splat(self.x))) };
    }
};

const distribution: @Vector(16, f32) = .{ 0.85, 0.86, 0.87, 0.88, 0.89, 0.90, 0.91, 0.92, 0.93, 0.94, 0.95, 0.96, 0.97, 0.98, 0.99, 1.00 };

pub fn print_attack(attack: [16]f32) void {
    std.debug.print(".{{", .{});
    for (attack, 1..) |x, i| {
        std.debug.print("{d}", .{x});
        if (i != attack.len) {
            std.debug.print(", ", .{});
        }
    }
    std.debug.print("}}", .{});
}

pub fn base_damage(level: f32, power: f32, a: f32, d: f32, before_distribution: []const f32) PokeInt {
    var damage = PokeInt.init(level * 0.4 + 2);
    damage.mul(power * a / d);
    damage.set(damage.x / 50 + 2);
    for (before_distribution) |modifier| {
        damage.mul(modifier);
    }
    return damage;
}

pub fn full_attack(level: f32, power: f32, a: f32, d: f32, before_distribution: []const f32, after_distribution: []const f32) PokeInt16 {
    const base = base_damage(level, power, a, d, before_distribution);
    var result = base.distribute();
    for (after_distribution) |modifier| {
        result.mul(modifier);
    }
    return result;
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
    try test_attack(correct, full_attack(100, 110, 220, 206, &.{}, &.{1.5}));
}

// remember no snow, tackle
test "bulbasaur charmander showdown" {
    const correct: [16]f32 = .{ 32, 32, 33, 33, 33, 34, 34, 34, 35, 35, 36, 36, 36, 37, 37, 38 };
    try test_attack(correct, full_attack(100, 40, 134, 122, &.{}, &.{}));
}

// https://www.pikalytics.com/calc
test "abomasnow default pikalytics" {
    const correct: [16]f32 = .{ 69, 70, 70, 72, 72, 73, 75, 75, 76, 76, 78, 78, 79, 79, 81, 82 };
    try test_attack(correct, full_attack(50, 110, 158, 105, &.{0.75}, &.{1.5}));
}
