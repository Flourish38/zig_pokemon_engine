const std = @import("std");
const common = @import("common.zig");
const as_f32 = common.as_f32;
const PokeInt = common.PokeInt;
const PokeInt16 = common.PokeInt16;

pub const Move = struct {
    pp: u8,
    effect: Effect,

    pub const Effect = union(enum) {
        // typ: Type,
        // category: Category,
        // accuracy: u8,
        power: u16,
        stat_modification: common.Stat.Modification,
    };
};

pub const AttackHistory = struct {
    len: u16,
    data: [15]Attack,

    pub const empty: AttackHistory = .{ .len = 0, .data = undefined };

    pub fn attacks(self: *const AttackHistory) []const Attack {
        return self.data[0..self.len];
    }

    pub fn add(self: *AttackHistory, attack: Attack) !void {
        if (self.len >= self.data.len) {
            return error.TooManyAttacks;
        }
        self.data[self.len] = attack;
        self.len += 1;
        std.sort.insertion(u16, @ptrCast(self.data[0..self.len]), {}, std.sort.desc(u16));
    }
};

pub const Attack = packed struct(u16) {
    ctx: AttackContext,
    base: u12,

    pub fn distribute(self: Attack) PokeInt16 {
        return self.ctx.apply(PokeInt.init(self.base).distribute());
    }
};

pub const AttackContext = packed struct(u4) {
    stab: bool,
    type: i3,

    pub fn as_attack(self: AttackContext, base: PokeInt) Attack {
        return .{ .base = base.as(u12), .ctx = self };
    }

    pub fn max_damage(self: AttackContext, base: PokeInt) PokeInt {
        var result = base;
        if (self.stab) {
            result = result.mul(1.5);
        }
        result = switch (self.type) {
            0 => result,
            1...3 => |t| result.mul(as_f32(@as(u8, 1) << @abs(t))),
            -4...-1 => |t| result.mul(1 / as_f32(@as(u8, 1) << @abs(t))),
        };
        return result;
    }

    pub fn min_damage(self: AttackContext, base: PokeInt) PokeInt {
        return self.max_damage(base.mul(0.85));
    }

    pub fn apply(self: AttackContext, distributed: PokeInt16) PokeInt16 {
        var result = distributed;
        if (self.stab) {
            result = result.mul(1.5);
        }
        result = switch (self.type) {
            0 => result,
            1...3 => |t| result.mul(as_f32(@as(u8, 1) << @abs(t))),
            -4...-1 => |t| result.mul(1 / as_f32(@as(u8, 1) << @abs(t))),
        };
        return result;
    }
};

pub const BaseDamageContext = struct {
    spread: bool = false,
    weather: enum { neutral, boosted, weakened } = .neutral,
    crit: bool = false,

    pub fn apply(self: BaseDamageContext, base: PokeInt) PokeInt {
        var result = base;
        if (self.spread) {
            result = result.mul(0.75);
        }
        result = switch (self.weather) {
            .boosted => result.mul(1.5),
            .weakened => result.mul(0.5),
            .neutral => result,
        };
        if (self.crit) {
            result = result.mul(1.5);
        }
        return result;
    }

    pub fn formula(self: BaseDamageContext, level: f32, power: f32, a: f32, d: f32) PokeInt {
        const numerator = PokeInt.init(level * 0.4 + 2.0).mul(power * a / d);
        // addition my detested
        const base = PokeInt.init(numerator.x / 50 + 2.0);
        return self.apply(base);
    }
};

fn full_attack(level: f32, power: f32, a: f32, d: f32, base_ctx: BaseDamageContext, atk_ctx: AttackContext) PokeInt16 {
    return atk_ctx.apply(base_ctx.formula(level, power, a, d).distribute());
}

fn test_attack(
    correct: [16]f32,
    attack: PokeInt16,
) !void {
    const diff: [16]bool = correct != attack.x;
    var no_diff = true;
    for (diff, 0..) |b, i| {
        if (b) {
            std.debug.print("{d:2}:\t{d} should be {d}\n", .{ i, attack.as(u16)[i], correct[i] });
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

test "bulbasaur charmander lvl 5 crit" {
    const correct: [16]f32 = .{ 5, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 7 };
    try test_attack(correct, full_attack(5, 40, 11, 10, .{ .crit = true }, .{ .stab = false, .type = 0 }));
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
    var buf: [81]u8 = @splat(0);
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
