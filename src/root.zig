const std = @import("std");
const assert = std.debug.assert;

fn as_f32(x: anytype) f32 {
    return @floatFromInt(x);
}

// pub const AttackHistories = struct {
//     attacks: std.ArrayHashMap(AttackHistory, void, std.array_hash_map.AutoContext(AttackHistory), false),

//     pub fn init(alloc: std.mem.Allocator) AttackHistories {
//         var attacks = std.ArrayHashMap.init(alloc);
//         // always put no attack history at index 0
//         attacks.put(AttackHistory.empty, void);
//         return .{ .attacks = attacks };
//     }

//     pub fn get_index(self: AttackHistories, key: AttackHistory) !u32 {
//         const result = try self.attacks.getOrPut(key);
//         return result.index;
//     }

//     pub fn get(self: AttackHistories, index: u32) [8]Attack {
//         return self.attacks.unmanaged.entries.get(index).key;
//     }

//     pub fn deinit(self: AttackHistories) void {
//         self.attacks.deinit();
//     }
// };

pub const Pokemon = struct {
    max_remaining_hp: u16,
    min_remaining_hp: u16,
    atk: u16,
    def: u16,
    spe: u16,
    level: u8,
    attack_history: AttackHistory,

    pub fn init(hp: u16, atk: u16, def: u16, spe: u16, level: u8) Pokemon {
        return .{ .max_remaining_hp = hp, .min_remaining_hp = hp, .atk = atk, .def = def, .spe = spe, .level = level, .attack_history = AttackHistory.empty() };
    }

    pub fn receive_attack(self: *Pokemon, level: u8, a: u16, power: u16, base_ctx: BaseDamageContext, attack_ctx: AttackContext) !bool {
        const base = base_damage(as_f32(level), as_f32(power), as_f32(a), as_f32(self.def)).apply(base_ctx);
        self.max_remaining_hp -|= base.min_damage(attack_ctx).as(u16);
        self.min_remaining_hp -|= base.max_damage(attack_ctx).as(u16);
        if (self.max_remaining_hp == 0) return true;
        try self.attack_history.add(base.as_attack(attack_ctx));
        return self.min_remaining_hp == 0;
    }

    pub fn p_dead(self: Pokemon) f64 {
        if (self.min_remaining_hp > 0) return 0;
        if (self.max_remaining_hp == 0) return 1;
        // P(dead) between 0 and 1, must be computed
        var distribution: [128]u32 = @splat(0);
        distribution[self.max_remaining_hp - 1] = 1;
        var dead: u64 = 0;
        for (self.attack_history.attacks()) |attack| {
            dead *= 16;
            const distributed = attack.distribute().as(u16);
            const min_damage = distributed[0];
            var n_min_damage: u4 = 0;
            // since these all mutate the current index, we need to count how
            // many there are so that they can all be done at once.
            for (distributed) |damage| {
                if (damage != min_damage)
                    break;
                n_min_damage += 1;
            }
            for (distribution[0..self.max_remaining_hp], 0..) |p, extra_hp| {
                if (p == 0) continue;
                // safe to mutate since we already captured its value in `p`
                distribution[extra_hp] *= n_min_damage;
                for (distributed[n_min_damage..]) |damage| {
                    const extra_damage = damage - min_damage;
                    if (extra_damage > extra_hp) {
                        dead += p;
                    } else {
                        distribution[extra_hp - extra_damage] += p;
                    }
                }
            }
        }
        return @as(f64, @floatFromInt(dead)) / @as(f64, @floatFromInt(@as(u64, 1) << @truncate(4 * self.attack_history.len)));
    }
};

pub const AttackHistory = struct {
    len: u16,
    data: [7]Attack,

    // pub const empty: AttackHistory = ;

    pub fn attacks(self: *const AttackHistory) []const Attack {
        return self.data[0..self.len];
    }

    pub fn add(self: *AttackHistory, attack: Attack) !void {
        if (self.len >= 7) {
            return error.TooManyAttacks;
        }
        self.data[self.len] = attack;
        self.len += 1;
    }

    pub fn empty() AttackHistory {
        const a: Attack = .{ .base = 0, .ctx = .{ .stab = false, .type = 0 } };
        return .{ .len = 0, .data = .{a} ** 7 };
    }
};

pub const Attack = packed struct(u16) {
    ctx: AttackContext,
    base: u12,

    pub fn distribute(self: Attack) PokeInt16 {
        return PokeInt.init(self.base).distribute().apply(self.ctx);
    }
};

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
        result = switch (ctx.type) {
            0 => result,
            1...3 => |t| result.mul(as_f32(@as(u8, 1) << @abs(t))),
            -4...-1 => |t| result.mul(1 / as_f32(@as(u8, 1) << @abs(t))),
        };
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
    pub fn as_attack(self: PokeInt, ctx: AttackContext) Attack {
        return .{ .base = self.as(u12), .ctx = ctx };
    }
    pub fn max_damage(self: PokeInt, ctx: AttackContext) PokeInt {
        var result = self;
        if (ctx.stab) {
            result = result.mul(1.5);
        }
        result = switch (ctx.type) {
            0 => result,
            1...3 => |t| result.mul(as_f32(@as(u8, 1) << @abs(t))),
            -4...-1 => |t| result.mul(1 / as_f32(@as(u8, 1) << @abs(t))),
        };
        return result;
    }
    pub fn min_damage(self: PokeInt, ctx: AttackContext) PokeInt {
        return self.mul(0.85).max_damage(ctx);
    }
    pub fn distribute(self: PokeInt) PokeInt16 {
        return .{ .x = @floor(attack_distribution * @as(@Vector(16, f32), @splat(self.x))) };
    }
};

const attack_distribution: @Vector(16, f32) = .{ 0.85, 0.86, 0.87, 0.88, 0.89, 0.90, 0.91, 0.92, 0.93, 0.94, 0.95, 0.96, 0.97, 0.98, 0.99, 1.00 };

pub const BaseDamageContext = struct {
    spread: bool = false,
    weather: enum { neutral, boosted, weakened } = .neutral,
    crit: bool = false,
};

pub fn base_damage(level: f32, power: f32, a: f32, d: f32) PokeInt {
    const numerator = PokeInt.init(level * 0.4 + 2).mul(power * a / d);
    // addition my detested
    return PokeInt.init(numerator.x / 50 + 2);
}

pub fn full_attack(level: f32, power: f32, a: f32, d: f32, base_ctx: BaseDamageContext, atk_ctx: AttackContext) PokeInt16 {
    return base_damage(level, power, a, d, base_ctx).apply(base_ctx).distribute().apply(atk_ctx);
}

fn test_attack(
    correct: [16]f32,
    attack: PokeInt16,
) !void {
    const diff: [16]bool = correct != attack.x;
    var no_diff = true;
    for (diff, 0..) |b, i| {
        if (b) {
            std.debug.print("{d:2} ({d:.2}):\t{d} should be {d}\n", .{ i, attack_distribution[i], attack.as(u16)[i], correct[i] });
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

test "AttackHistory size" {
    comptime assert(@sizeOf(AttackHistory) == 16);
}
