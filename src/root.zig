const std = @import("std");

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

const f32x16 = @Vector(16, f32);

const distribution: f32x16 = .{ 0.85, 0.86, 0.87, 0.88, 0.89, 0.90, 0.91, 0.92, 0.93, 0.94, 0.95, 0.96, 0.97, 0.98, 0.99, 1.00 };

inline fn as_f32(x: anytype) f32 {
    return @as(f32, @floatFromInt(x));
}

inline fn splat16(x: f32) f32x16 {
    return @as(f32x16, @splat(x));
}

fn base_damage(level: f32, power: f32, a: f32, d: f32, before_distribution: []const f32) f32 {
    const num_1 = @floor(level * 0.4 + 2);
    const num_2 = @floor(num_1 * power * a / d);
    var result = @floor(num_2 / 50 + 2);
    for (before_distribution) |modifier| {
        result = @floor(result * modifier);
    }
    return result;
}

pub fn full_attack(level: f32, power: f32, a: f32, d: f32, before_distribution: []const f32, after_distribution: []const f32) f32x16 {
    const base = base_damage(level, power, a, d, before_distribution);
    var result = @floor(distribution * splat16(base));
    for (after_distribution) |modifier| {
        result = @floor(result * splat16(modifier));
    }
    return result;
}

fn test_attack(
    correct: f32x16,
    attack: f32x16,
) !void {
    const diff: [16]bool = correct != attack;
    var no_diff = true;
    for (diff, 0..) |b, i| {
        if (b) {
            std.debug.print("{d:2} ({d:.2}):\t{d} should be {d}\n", .{ i, distribution[i], attack[i], correct[i] });
            no_diff = false;
        }
    }
    try std.testing.expect(no_diff);
}

// https://calc.pokemonshowdown.com/
test "abomasnow default showdown" {
    const correct: f32x16 = .{ 127, 129, 130, 132, 133, 135, 136, 138, 139, 141, 142, 144, 145, 147, 148, 150 };
    try test_attack(correct, full_attack(100, 110, 220, 206, &.{}, &.{1.5}));
}

// remember no snow, tackle
test "bulbasaur charmander showdown" {
    const correct: f32x16 = .{ 32, 32, 33, 33, 33, 34, 34, 34, 35, 35, 36, 36, 36, 37, 37, 38 };
    try test_attack(correct, full_attack(100, 40, 134, 122, &.{}, &.{}));
}

// https://www.pikalytics.com/calc
test "abomasnow default pikalytics" {
    const correct: f32x16 = .{ 69, 70, 70, 72, 72, 73, 75, 75, 76, 76, 78, 78, 79, 79, 81, 82 };
    try test_attack(correct, full_attack(50, 110, 158, 105, &.{0.75}, &.{1.5}));
}
