const std = @import("std");
const common = @import("common.zig");
const move_effects = @import("move_effects.zig");
const assert = std.debug.assert;
const as_f32 = common.as_f32;
const PokeInt = common.PokeInt;
const Move = move_effects.Move;
const Color = std.Io.tty.Color;
const Stat = common.Stat;

pub const Pokemon = struct {
    max_hp: u16,
    atk: PokeInt,
    def: PokeInt,
    spe: PokeInt,
    level: u8,
    moves: [4]?Move.Effect,
    max_pp: [4]u8,

    pub fn init(hp: u16, atk: u16, def: u16, spe: u16, level: u8, moves: [4]?Move) Pokemon {
        assert(hp > 0);
        assert(level > 0 and level <= 100);
        var saw_null_move = false;
        var effects: [4]?Move.Effect = @splat(null);
        var max_pp: [4]u8 = undefined;
        for (moves, 0..) |m, i| {
            if (m) |move| {
                assert(!saw_null_move);
                effects[i] = move.effect;
                max_pp[i] = move.pp;
            } else {
                saw_null_move = true;
            }
        }

        return .{
            .max_hp = hp,
            .atk = .init(atk),
            .def = .init(def),
            .spe = .init(spe),
            .level = level,
            .moves = effects,
            .max_pp = max_pp,
        };
    }

    pub fn instantiate(self: *const Pokemon) Status {
        return .{ .max_remaining_hp = self.max_hp, .min_remaining_hp = self.max_hp, .base = self, .pp = self.max_pp };
    }
};

pub const Status = struct {
    max_remaining_hp: u16,
    min_remaining_hp: u16,
    base: *const Pokemon,
    pp: [4]u8,
    modifiers: struct {
        atk: Stat.Modifier = @enumFromInt(0),
        def: Stat.Modifier = @enumFromInt(0),
        spe: Stat.Modifier = @enumFromInt(0),
    } = .{},
    denominator: u64 = 1,
    attack_history: move_effects.AttackHistory = move_effects.AttackHistory.empty,

    pub fn receive_attack(self: Status, level: u8, a: f32, power: u16, base_ctx: move_effects.BaseDamageContext, attack_ctx: move_effects.AttackContext) !struct { f64, Status } {
        const def = if (base_ctx.crit) self.get_stat_no_boosts(.def) else self.get_stat(.def);
        const base = base_ctx.formula(as_f32(level), as_f32(power), a, def);
        const new_max_remaining_hp = self.max_remaining_hp -| attack_ctx.min_damage(base).as(u16);

        // if pokemon is guaranteed to die,
        // the attack does not need to be stored
        if (new_max_remaining_hp == 0) {
            return .{ 1.0, self.dead() };
        }

        var new = self;
        try new.attack_history.add(attack_ctx.as_attack(base));
        new.denominator *= 16;
        new.max_remaining_hp = new_max_remaining_hp;
        new.min_remaining_hp -|= attack_ctx.max_damage(base).as(u16);
        const p = new.p_dead();
        return .{ p, new };
    }

    pub fn receive_stat_modification(self: Status, stat_modification: Stat.Modification) Status {
        var new = self;
        const modifier: *Stat.Modifier = switch (stat_modification.stat) {
            .atk => &new.modifiers.atk,
            .def => &new.modifiers.def,
            else => unreachable,
        };
        modifier.* = modifier.add(stat_modification.modifier);
        return new;
    }

    pub fn get_stat(self: Status, comptime stat: common.Stat) f32 {
        const base_stat: PokeInt = @field(self.base, @tagName(stat));
        const multiplier: f32 = @field(self.modifiers, @tagName(stat)).multiplier();
        return base_stat.mul(multiplier).x;
    }

    pub fn get_stat_no_drops(self: Status, comptime stat: common.Stat) f32 {
        const base_stat: PokeInt = @field(self.base, @tagName(stat));
        const multiplier: f32 = @field(self.modifiers, @tagName(stat)).multiplier();
        return base_stat.mul(@max(1.0, multiplier)).x;
    }

    pub fn get_stat_no_boosts(self: Status, comptime stat: common.Stat) f32 {
        const base_stat: PokeInt = @field(self.base, @tagName(stat));
        const multiplier: f32 = @field(self.modifiers, @tagName(stat)).multiplier();
        return base_stat.mul(@min(1.0, multiplier)).x;
    }

    // if this is called twice on the same pokemon, the result will be @floor of what it was the first time.
    fn p_dead(self: *Status) f64 {
        if (self.min_remaining_hp > 0) return 0.0;
        if (self.max_remaining_hp == 0) return 1.0;
        // P(dead) between 0 and 1, must be computed
        const Den = @TypeOf(self.denominator);
        const Dead = u64;
        comptime assert(@typeInfo(Dead).int.bits >= @typeInfo(Den).int.bits);

        var dist: [128]Den = .{0} ** 128;
        dist[self.max_remaining_hp - 1] = 1;
        var total_dead: Dead = 0;
        for (self.attack_history.attacks()) |attack| {
            total_dead *= 16;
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
            for (dist[0..self.max_remaining_hp], 0..) |p, extra_hp| {
                if (p == 0) continue;
                // safe to mutate since we already captured its value in `p`
                dist[extra_hp] *= n_min_damage;
                for (distributed[n_min_damage..]) |damage| {
                    const extra_damage = damage - min_damage;
                    if (extra_damage > extra_hp) {
                        total_dead += p;
                    } else {
                        dist[extra_hp - extra_damage] += p;
                    }
                }
            }
        }
        const total_denominator = if (self.attack_history.len == @typeInfo(Dead).int.bits / 4) 0 else @as(Dead, 1) << @intCast(4 * self.attack_history.len);
        assert(common.stats.pRemainingTotal(dist, @truncate(total_denominator)) == total_dead);
        const next_denominator: Den = @intCast(total_denominator -% total_dead);
        const previously_dead = total_denominator -% self.denominator;
        const newly_dead = total_dead - previously_dead;
        assert(newly_dead != 0);
        const result: f64 = @as(f64, @floatFromInt(newly_dead)) / @as(f64, @floatFromInt(self.denominator));
        self.denominator = next_denominator;
        for (dist, 1..) |p, new_min_remaining_hp| {
            if (p != 0) {
                self.min_remaining_hp = @intCast(new_min_remaining_hp);
                break;
            }
        }
        return result;
    }

    pub fn dead(self: Status) Status {
        var new = self;
        new.min_remaining_hp = 0;
        new.max_remaining_hp = 0;
        assert(new.p_dead() == 1.0);
        return new;
    }

    const Healthbar = struct {
        always: u8,
        sometimes: u8,

        pub fn format(f: Healthbar, writer: *std.Io.Writer) !void {
            const blank = 48 - f.always - f.sometimes;
            const always_color, const next_color: u8 = switch (f.always) {
                0...9 => .{ Color.red, 9 },
                10...24 => .{ Color.yellow, 24 },
                25...48 => .{ Color.green, 48 },
                else => unreachable,
            };
            try writer.writeByte('[');
            const config = std.Io.tty.Config.detect(std.fs.File.stdout());
            config.setColor(writer, always_color) catch return error.WriteFailed;
            try writer.splatByteAll('=', f.always);
            if (f.always + f.sometimes > next_color) {
                try writer.splatByteAll('-', next_color - f.always);
                config.setColor(writer, switch (always_color) {
                    .red => .yellow,
                    .yellow => .green,
                    else => unreachable,
                }) catch return error.WriteFailed;
                try writer.splatByteAll('-', f.sometimes + f.always - next_color);
            } else {
                try writer.splatByteAll('-', f.sometimes);
            }
            try writer.splatByteAll(' ', blank);
            config.setColor(writer, Color.reset) catch return error.WriteFailed;
            try writer.writeByte(']');
        }
    };

    pub fn healthbar(self: Status) Healthbar {
        const full_bar = PokeInt.init(48);
        const min_ratio = as_f32(self.min_remaining_hp) / as_f32(self.base.max_hp);
        const max_ratio = as_f32(self.max_remaining_hp) / as_f32(self.base.max_hp);
        const always = if (self.min_remaining_hp == 0) 0 else @max(full_bar.mul(min_ratio).as(u8), 1);
        const sometimes = if (self.max_remaining_hp == 0) 0 else @max(full_bar.mul(max_ratio).as(u8), 1) - always;
        return .{ .always = always, .sometimes = sometimes };
    }
};

test "lvl 5 Bulbasaur Charmander Nocrit" {
    var bulbasaur = Status.init(21, 11, 11, 11, 5);
    var charmander = Status.init(20, 11, 10, 13, 5);

    var bulbasaur_wins: f64 = 0.0;
    var charmander_wins: f64 = 0.0;
    var p_remaining: f64 = 1.0;
    while (true) {
        bulbasaur = try bulbasaur.receive_attack(charmander.level, charmander.get_stat(.atk), 40, .{}, .{ .stab = false, .type = 0 });
        if (bulbasaur.min_remaining_hp == 0) {
            charmander_wins += p_remaining * bulbasaur.p_dead();
            p_remaining = 1.0 - (bulbasaur_wins + charmander_wins);
        }
        if (bulbasaur.max_remaining_hp == 0) break;
        charmander = try charmander.receive_attack(bulbasaur.level, bulbasaur.get_stat(.atk), 40, .{}, .{ .stab = false, .type = 0 });
        if (charmander.min_remaining_hp == 0) {
            bulbasaur_wins += p_remaining * charmander.p_dead();
            p_remaining = 1.0 - (bulbasaur_wins + charmander_wins);
        }
        if (charmander.max_remaining_hp == 0) break;
    }
    try std.testing.expect(@abs(p_remaining) < 1.0 / @as(f64, @floatFromInt(1 << 4 * 6))); // should be exactly 0, but it's fine if it's not
    try std.testing.expect(0.275799 < charmander_wins and charmander_wins < 0.2758); // calculated externally, this is (1 - 1/16^4)(1 - (15/16)^5)
}
