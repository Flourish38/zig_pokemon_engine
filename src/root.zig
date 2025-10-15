const std = @import("std");
const stats = @import("stats.zig");
const MultiSlice = @import("multi_slice.zig").MultiSlice;
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Color = std.Io.tty.Color;

fn as_f32(x: anytype) f32 {
    return @floatFromInt(x);
}

pub fn CacheSet(T: type, I: type) type {
    return struct {
        data: std.ArrayHashMapUnmanaged(T, void, std.array_hash_map.AutoContext(T), false),

        const Index = enum(I) { _ };

        const empty: @This() = .{ .data = .empty };

        pub fn deinit(self: *@This(), alloc: Allocator) void {
            self.data.deinit(alloc);
        }

        pub fn add(self: *@This(), alloc: Allocator, item: T) !Index {
            const result = try self.data.getOrPut(alloc, item);
            return @enumFromInt(result.index);
        }

        pub fn get(self: @This(), index: Index) T {
            return self.data.entries.slice().items(.key)[@intFromEnum(index)];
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

fn last(T: type, slice: []T) T {
    return slice[slice.len - 1];
}

pub const Fields = struct {
    const Entry = struct {
        p: f64,
        v: Field,
    };
    const D = MultiSlice(Entry);
    const Index = CacheSet(Field, u32).Index;

    const GameTreeNode = struct {
        parent: u32,
        field: Index,
        p: f64,
    };

    game_tree: std.MultiArrayList(GameTreeNode),
    fields: CacheSet(Field, u32),
    unprocessed: std.ArrayList(u32),

    pub fn init(alloc: Allocator, field: Field) !Fields {
        const fields = CacheSet(Field, u32).empty;
        const game_tree = std.MultiArrayList(GameTreeNode).empty;
        const unprocessed = std.ArrayList(u32).empty;
        var result = Fields{ .fields = fields, .unprocessed = unprocessed, .game_tree = game_tree };
        try result.add_node(alloc, 0, 1.0, field);
        return result;
    }

    fn add_node(self: *Fields, alloc: Allocator, parent: u32, p: f64, field: Field) !void {
        const initial_count = self.fields.count();
        const index = try self.fields.add(alloc, field);
        errdefer self.fields.undo(initial_count);
        const i = self.game_tree.len;
        try self.game_tree.append(alloc, .{ .parent = parent, .field = index, .p = p });
        errdefer self.game_tree.len -= 1;
        if (field.winner()) |_| {} else {
            try self.unprocessed.append(alloc, @intCast(i));
        }
    }

    pub fn resolve_turn(self: *Fields, alloc: Allocator, i: u32, moves: [2]MoveEffect) !void {
        // undo in case of error
        const initial_count = self.fields.count();
        const initial_game_tree_len = self.game_tree.len;
        errdefer self.fields.undo(initial_count);
        errdefer self.undo(initial_game_tree_len);

        const node = self.game_tree.get(i);
        const field = self.fields.get(node.field);
        if (field.pokes[1].spe == field.pokes[0].spe) return error.SpeedTie;
        const goes_first: u1 = if (field.pokes[0].spe > field.pokes[1].spe) 0 else 1;

        var first_buf: D.Array(3) = undefined;
        const first_outcomes = try field.possible_outcomes(goes_first, moves[goes_first], first_buf.slice());
        for (first_outcomes.items(.v), first_outcomes.items(.p)) |outcome, outcome_p| {
            const p = node.p * outcome_p;
            if (outcome.winner()) |_| { // if the game is over, the other pokemon doesn't need to take its turn and it doesn't need to go in the queue
                try self.add_node(alloc, i, p, outcome);
            } else {
                var second_buf: D.Array(3) = undefined;
                const second_outcomes = try outcome.possible_outcomes(1 - goes_first, moves[1 - goes_first], second_buf.slice());
                for (second_outcomes.items(.v), second_outcomes.items(.p)) |result, result_p| {
                    try self.add_node(alloc, i, p * result_p, result);
                }
            }
        }
    }

    fn undo(self: *Fields, target_game_tree_len: usize) void {
        while (self.game_tree.len > target_game_tree_len) {
            _ = self.game_tree.pop();
            if (last(u32, self.unprocessed.items) == self.game_tree.len) {
                _ = self.unprocessed.pop();
            }
        }
    }

    pub fn p_win(self: Fields, winner: u1) f64 {
        var p: f64 = 0.0;
        const slice = self.game_tree.slice();
        for (slice.items(.field), 0..) |index, i| {
            if (self.fields.get(index).winner()) |w| {
                if (w == winner) {
                    p += slice.items(.p)[i];
                }
            }
        }
        return p;
    }

    pub fn deinit(self: *Fields, alloc: Allocator) void {
        self.unprocessed.deinit(alloc);
        self.game_tree.deinit(alloc);
        self.fields.deinit(alloc);
    }

    const Formatter = struct {
        fields: *const Fields,
        i: u32,

        pub fn format(f: Formatter, writer: *std.Io.Writer) !void {
            const node = f.fields.game_tree.get(f.i);
            const field = f.fields.fields.get(node.field);
            if (node.parent != f.i) {
                const parent_node = f.fields.game_tree.get(node.parent);
                try writer.print("{f}\n{d} -> {d}:\t{d}\n", .{ f.fields.formatter(node.parent), node.parent, f.i, node.p / parent_node.p });
            }

            for (field.pokes) |p| {
                try writer.print("{}-{} / {}\t{f}\n", .{ p.min_remaining_hp, p.max_remaining_hp, p.max_hp, p.healthbar() });
            }
            try writer.print("{d}:\t{d}\n", .{ f.i, node.p });
        }
    };

    pub fn formatter(self: *const Fields, i: u32) Formatter {
        return .{ .fields = self, .i = i };
    }
};

// pub const Type = enum { normal, fighting, flying, poison, ground, rock, bug, ghost, steel, fire, water, grass, electric, psychic, ice, dragon, dark, fairy, typeless, stellar };

// pub const Category = enum {
//     physical,
//     special,
//     status,
// };

pub const Stat = enum {
    atk,
    def,
    spa,
    spd,
    spe,
};

pub const MoveEffect = union(enum) {
    // typ: Type,
    // category: Category,
    // accuracy: u8,
    power: u16,
    stat_modification: StatModification,
};

pub const Field = struct {
    pokes: [2]Pokemon,

    fn apply_outcome(self: Field, target: u1, new: Pokemon) Field {
        var result = self;
        result.pokes[target] = new;
        return result;
    }

    pub fn possible_outcomes(self: Field, move_user: u1, move: MoveEffect, buf: Fields.D) !Fields.D.Const {
        var outcomes = buf.list();
        errdefer assert(outcomes.slice.len == 0); // buffer is unmodified in the case of an error
        const move_target = 1 - move_user;
        const user = self.pokes[move_user];
        const target = self.pokes[move_target];
        switch (move) {
            .power => |power| {
                var no_crit = try target.receive_attack(user.level, user.get_stat(.atk), power, .{ .crit = false }, .{ .stab = false, .type = 0 });
                const no_crit_p_dead = no_crit.p_dead();
                if (no_crit_p_dead == 1.0) {
                    outcomes.appendAssumeCapacity(.{ .p = 1.0, .v = self.apply_outcome(move_target, no_crit) });
                    return outcomes.slice.asConst();
                }
                var crit = try target.receive_attack(user.level, user.get_stat_no_drops(.atk), power, .{ .crit = true }, .{ .stab = false, .type = 0 });
                const crit_p_dead = crit.p_dead();
                if (no_crit_p_dead > 0.0) {
                    assert(crit_p_dead > 0.0);
                    const p_dead = (crit_p_dead + 23.0 * no_crit_p_dead) / 24.0;
                    outcomes.appendAssumeCapacity(.{ .p = p_dead, .v = self.apply_outcome(move_target, no_crit.dead()) });

                    if (crit_p_dead < 1.0) {
                        outcomes.appendAssumeCapacity(.{ .p = (1.0 - crit_p_dead) / 24.0, .v = self.apply_outcome(move_target, crit) });
                    }
                    outcomes.appendAssumeCapacity(.{ .p = 1.0 - (1.0 + 23.0 * no_crit_p_dead) / 24.0, .v = self.apply_outcome(move_target, no_crit) });
                } else {
                    outcomes.appendAssumeCapacity(.{ .p = 23.0 / 24.0, .v = self.apply_outcome(move_target, no_crit) });

                    if (crit_p_dead == 0.0 or crit_p_dead == 1.0) {
                        outcomes.appendAssumeCapacity(.{ .p = 1.0 / 24.0, .v = self.apply_outcome(move_target, crit) });
                    } else {
                        outcomes.appendAssumeCapacity(.{ .p = crit_p_dead / 24.0, .v = self.apply_outcome(move_target, crit.dead()) });
                        outcomes.appendAssumeCapacity(.{ .p = (1.0 - crit_p_dead) / 24.0, .v = self.apply_outcome(move_target, crit) });
                    }
                }
            },
            .stat_modification => |stat_modification| {
                const new_target = target.receive_stat_modification(stat_modification);
                outcomes.appendAssumeCapacity(.{ .p = 1.0, .v = self.apply_outcome(move_target, new_target) });
            },
        }

        return outcomes.slice.asConst();
    }

    // pub fn num_outcomes(self: Field, move_user: u1, move: []MoveEffect) !usize {
    //     const user = self.pokes[move_user];
    //     const target = self.pokes[1 - move_user];
    //     var no_crit = try target.receive_attack(user.level, user.get_stat(.atk), move.power, .{ .crit = false }, .{ .stab = false, .type = 0 });
    //     const no_crit_p_dead = no_crit.p_dead();
    //     if (no_crit_p_dead == 1.0) return 1;
    //     var crit = try target.receive_attack(user.level, user.get_stat(.atk), move.power, .{ .crit = true }, .{ .stab = false, .type = 0 });
    //     const crit_p_dead = crit.p_dead();
    //     return if (crit_p_dead == 0.0 or crit_p_dead == 1.0) 2 else 3;
    // }

    pub fn winner(self: Field) ?u1 {
        if (self.pokes[1].max_remaining_hp == 0) {
            return 0;
        } else if (self.pokes[0].max_remaining_hp == 0) {
            return 1;
        } else {
            return null;
        }
    }
};

pub const StatModifier = enum(i4) {
    TOO_HIGH = 7,
    TOO_LOW = -7,
    TOO_TOO_LOW = -8,
    _,

    pub fn multiplier(mod: StatModifier) f32 {
        switch (mod) {
            .TOO_HIGH, .TOO_LOW, .TOO_TOO_LOW => unreachable,
            else => {},
        }
        return if (mod.int() < 0) 2.0 / (2.0 - as_f32(mod.int())) else (2.0 + as_f32(mod.int())) / 2.0;
    }

    pub fn add(mod: StatModifier, b: StatModifier) StatModifier {
        const output = mod.int() +| b.int();

        return @enumFromInt(std.math.clamp(output, -6, 6));
    }

    fn int(mod: StatModifier) i4 {
        return @intFromEnum(mod);
    }
};

pub const StatModification = struct {
    stat: Stat,
    modifier: StatModifier,
};

pub const Pokemon = struct {
    max_remaining_hp: u16,
    min_remaining_hp: u16,
    max_hp: u16,
    atk: u16,
    atk_boosts: StatModifier = @enumFromInt(0),
    def: u16,
    def_boosts: StatModifier = @enumFromInt(0),
    spe: u16,
    level: u8,
    denominator: u64 = 1,
    attack_history: AttackHistory,

    pub fn init(hp: u16, atk: u16, def: u16, spe: u16, level: u8) Pokemon {
        return .{ .max_remaining_hp = hp, .min_remaining_hp = hp, .max_hp = hp, .atk = atk, .def = def, .spe = spe, .level = level, .attack_history = AttackHistory.empty };
    }

    pub fn receive_attack(self: Pokemon, level: u8, a: f32, power: u16, base_ctx: BaseDamageContext, attack_ctx: AttackContext) !Pokemon {
        const def = if (base_ctx.crit) self.get_stat_no_boosts(.def) else self.get_stat(.def);
        const base = base_damage(as_f32(level), as_f32(power), a, def).apply(base_ctx);
        const new_max_remaining_hp = self.max_remaining_hp -| base.min_damage(attack_ctx).as(u16);

        // if pokemon is guaranteed to die,
        // the attack does not need to be stored
        var new = self;
        if (new_max_remaining_hp == 0) {
            new.max_remaining_hp = 0;
            new.min_remaining_hp = 0;
            return new;
        }

        try new.attack_history.add(base.as_attack(attack_ctx));
        new.denominator *= 16;
        new.max_remaining_hp = new_max_remaining_hp;
        new.min_remaining_hp -|= base.max_damage(attack_ctx).as(u16);
        return new;
    }

    pub fn receive_stat_modification(self: Pokemon, stat_modification: StatModification) Pokemon {
        var new = self;
        const boost = switch (stat_modification.stat) {
            .atk => &new.atk_boosts,
            .def => &new.def_boosts,
            else => unreachable,
        };
        boost.* = boost.add(stat_modification.modifier);
        return new;
    }

    pub fn get_stat(self: Pokemon, comptime stat: Stat) f32 {
        return switch (stat) {
            .atk => PokeInt.init(self.atk).mul(self.atk_boosts.multiplier()).x,
            .def => PokeInt.init(self.def).mul(self.def_boosts.multiplier()).x,
            .spe => as_f32(self.spe),
            else => unreachable,
        };
    }

    pub fn get_stat_no_drops(self: Pokemon, comptime stat: Stat) f32 {
        return switch (stat) {
            .atk => PokeInt.init(self.atk).mul(@max(self.atk_boosts.multiplier(), 1.0)).x,
            .def => PokeInt.init(self.def).mul(@max(self.def_boosts.multiplier(), 1.0)).x,
            .spe => as_f32(self.spe),
            else => unreachable,
        };
    }

    pub fn get_stat_no_boosts(self: Pokemon, comptime stat: Stat) f32 {
        return switch (stat) {
            .atk => PokeInt.init(self.atk).mul(@min(self.atk_boosts.multiplier(), 1.0)).x,
            .def => PokeInt.init(self.def).mul(@min(self.def_boosts.multiplier(), 1.0)).x,
            .spe => as_f32(self.spe),
            else => unreachable,
        };
    }

    // if this is called twice on the same pokemon, the result will be @floor of what it was the first time.
    pub fn p_dead(self: *Pokemon) f64 {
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
        assert(stats.pRemainingTotal(dist, @truncate(total_denominator)) == total_dead);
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

    pub fn dead(self: Pokemon) Pokemon {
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

    pub fn healthbar(self: Pokemon) Healthbar {
        const full_bar = PokeInt.init(48);
        const min_ratio = as_f32(self.min_remaining_hp) / as_f32(self.max_hp);
        const max_ratio = as_f32(self.max_remaining_hp) / as_f32(self.max_hp);
        const always = if (self.min_remaining_hp == 0) 0 else @max(full_bar.mul(min_ratio).as(u8), 1);
        const sometimes = if (self.max_remaining_hp == 0) 0 else @max(full_bar.mul(max_ratio).as(u8), 1) - always;
        return .{ .always = always, .sometimes = sometimes };
    }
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
    return base_damage(level, power, a, d).apply(base_ctx).distribute().apply(atk_ctx);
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

test "lvl 5 Bulbasaur Charmander Nocrit" {
    var bulbasaur = Pokemon.init(21, 11, 11, 11, 5);
    var charmander = Pokemon.init(20, 11, 10, 13, 5);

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
