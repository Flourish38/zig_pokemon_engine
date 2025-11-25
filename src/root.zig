const std = @import("std");
pub const pokemon = @import("pokemon.zig");
pub const common = @import("common.zig");
pub const move_effects = @import("move_effects.zig");
const Status = pokemon.Status;
const MultiSlice = @import("multi_slice.zig").MultiSlice;
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const CacheMap = common.CacheMap;

/// the byte size of the index must fit in a usize.  This is a power of two
/// length * the size of an Index(u32).  The index is 8 bytes (3 bits repr)
/// and max_usize + 1 is not representable, so we need to subtract out 4 bits.
const max_representable_index_len = @bitSizeOf(usize) - 4;
const max_bit_index = @min(32, max_representable_index_len);
const min_bit_index = 5;
const max_capacity = (1 << max_bit_index) - 1;
const index_capacities = blk: {
    var caps: [max_bit_index + 1]u32 = undefined;
    for (caps[0..max_bit_index], 0..) |*item, i| {
        item.* = (1 << i) * 3 / 5;
    }
    caps[max_bit_index] = max_capacity;
    break :blk caps;
};

pub const Battle = struct {
    const Entry = struct {
        p: f64,
        v: Field,
    };
    const D = MultiSlice(Entry);
    const FieldIndex = enum(u32) { _ };

    const GameTreeNode = struct {
        parent: FieldIndex,
        actions: [2]u2,
        field: FieldIndex,
        p: f64,
    };

    alloc: Allocator,
    game_tree: std.MultiArrayList(GameTreeNode).Slice = .empty,
    fields: CacheMap(Field, FieldData, FieldIndex) = .empty,
    // unprocessed: std.ArrayList(u32),

    pub fn init(alloc: Allocator, pokes: *const [2]pokemon.Pokemon) !Battle {
        var result: Battle = .{ .alloc = alloc };
        try result.add_node(
            1.0,
            .{ 0, 0 },
            .{ .pokes = .{ pokes[0].instantiate(), pokes[1].instantiate() } },
            @enumFromInt(std.math.maxInt(@typeInfo(FieldIndex).@"enum".tag_type)),
        );
        return result;
    }

    fn add_node(self: *Battle, p: f64, actions: [2]u2, field: Field, parent: FieldIndex) !void {
        const initial_count = self.fields.count();
        const index = try self.fields.add(self.alloc, field);
        errdefer self.fields.undo(initial_count);
        // const i = self.game_tree.len;
        var mal = self.game_tree.toMultiArrayList();
        const old_bytes = mal.bytes;
        try mal.append(self.alloc, .{ .parent = parent, .field = index, .p = p, .actions = actions });
        if (self.game_tree.capacity == 0 or mal.bytes != old_bytes) {
            self.game_tree = mal.slice();
        } else {
            self.game_tree.len += 1;
        }
        // errdefer self.game_tree.len -= 1;
        // if (field.winner()) |_| {} else {
        //     try self.unprocessed.append(self.alloc, @intCast(i));
        // }
    }

    pub fn resolve_field(self: *Battle, i: FieldIndex) !void {
        const field_data = self.fields.getValue(i);
        if (field_data.children != 0) { // children cannot be 0 because index 0 is always a root node
            return; // already resolved, don't need to do anything!
        }
        const field = self.fields.get(i);
        if (field.winner()) |_| { // nothing to do, game's over.
            const field_data_mut = self.fields.getValuePtr(i);
            field_data_mut.children = @intCast(self.game_tree.len);
            return;
        }

        // undo in case of error
        const initial_count = self.fields.count();
        const initial_game_tree_len = self.game_tree.len;
        errdefer self.fields.undo(initial_count);
        errdefer self.game_tree.len = initial_game_tree_len;

        for (0..4) |a0| {
            if (field.pokes[0].base.moves[a0] == null or field.pokes[0].pp[a0] == 0) continue;
            for (0..4) |a1| {
                if (field.pokes[1].base.moves[a1] == null or field.pokes[1].pp[a1] == 0) continue;
                try self.resolve_turn(field, .{ @intCast(a0), @intCast(a1) }, i);
            }
        }

        const field_data_mut = self.fields.getValuePtr(i);
        field_data_mut.children = @intCast(initial_game_tree_len);
        field_data_mut.len = @intCast(self.game_tree.len - initial_game_tree_len);
    }

    fn resolve_turn(self: *Battle, field: Field, actions: [2]u2, fi: FieldIndex) !void {
        const initial_game_tree_len = self.game_tree.len;
        if (field.pokes[1].get_stat(.spe) == field.pokes[0].get_stat(.spe)) return error.SpeedTie;
        const goes_first: u1 = if (field.pokes[0].get_stat(.spe) > field.pokes[1].get_stat(.spe)) 0 else 1;

        var first_buf: D.Array(3) = undefined;
        const first_outcomes = try field.possible_outcomes(
            goes_first,
            actions[goes_first],
            first_buf.slice(),
        );
        for (first_outcomes.items(.v), first_outcomes.items(.p)) |outcome, outcome_p| {
            if (outcome.winner()) |_| { // if the game is over, the other pokemon doesn't need to take its turn and it doesn't need to go in the queue
                try self.add_node(outcome_p, actions, outcome, fi);
            } else {
                var second_buf: D.Array(3) = undefined;
                const second_outcomes = try outcome.possible_outcomes(
                    1 - goes_first,
                    actions[1 - goes_first],
                    second_buf.slice(),
                );
                for (second_outcomes.items(.v), second_outcomes.items(.p)) |result, result_p| {
                    try self.add_node(outcome_p * result_p, actions, result, fi);
                }
            }
        }
        assert(initial_game_tree_len != self.game_tree.len);
        assert(common.stats.pdf_to_cdf(
            self.game_tree.items(.p)[initial_game_tree_len..self.game_tree.len],
        ));
    }

    fn sample(self: *const Battle, rng: std.Random, i: FieldIndex) !u32 {
        const field_data = self.fields.getValue(i);
        if (field_data.children == 0) return error.NotResolved;
        const field = self.fields.get(i);
        if (field_data.len == 0) {
            assert(field.winner() != null);
            return error.TerminalState;
        }
        const a0 = rng.intRangeLessThan(u8, 0, field.num_actions(0));
        const a1 = rng.intRangeLessThan(u8, 0, field.num_actions(1));
        const p = rng.float(f64);
        var lo = field_data.children;
        var hi = lo + field_data.len - 1; // inclusive range
        while (hi - lo != 0) {
            const mid = (hi - lo) / 2 + lo;
            const actions = self.game_tree.items(.actions)[mid];
            if (actions[0] < a0) {
                lo = mid + 1;
                continue;
            }
            if (actions[0] > a0) {
                hi = mid - 1;
                continue;
            }
            if (actions[1] < a1) {
                lo = mid + 1;
                continue;
            }
            if (actions[1] > a1) {
                hi = mid - 1;
                continue;
            }
            // cdf allows for seamless sampling within binary search
            if (self.game_tree.items(.p)[mid] < p) {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        assert(@reduce(.And, self.game_tree.items(.actions)[lo] == @as(@Vector(2, u8), .{ a0, a1 })));
        return lo;
    }

    pub fn deinit(self: *Battle) void {
        self.game_tree.deinit(self.alloc);
        self.fields.deinit(self.alloc);
    }

    const Formatter = struct {
        battle: *const Battle,
        rng: std.Random,
        i: FieldIndex,

        pub fn format(f: Formatter, writer: *std.Io.Writer) !void {
            const field = f.battle.fields.get(f.i);
            try writer.print("{f}", .{field});
            const next_node_idx = f.battle.sample(f.rng, f.i) catch |e| switch (e) {
                error.TerminalState => return,
                error.NotResolved => return error.WriteFailed,
            };
            const next_node = f.battle.game_tree.get(next_node_idx);

            try writer.print("\n{d}:\t{d:0>5.2}%\n{f}", .{ next_node.field, 100.0 * f.battle.p_action(next_node_idx), f.battle.from(f.rng, next_node.field) });
        }
    };

    pub fn from(self: *const Battle, rng: std.Random, i: FieldIndex) Formatter {
        return .{ .battle = self, .rng = rng, .i = i };
    }

    pub fn p_action(self: *const Battle, i: u32) f64 {
        const node = self.game_tree.get(i);
        const prev_node = self.game_tree.get(i - 1);
        return if (prev_node.parent == node.parent and prev_node.actions[0] == node.actions[0] and prev_node.actions[1] == node.actions[1])
            node.p - prev_node.p
        else
            node.p;
    }

    fn sample_until_winner(self: *const Battle, rng: std.Random, i: FieldIndex) !u1 {
        const next_node_idx = self.sample(rng, i) catch |e| switch (e) {
            error.TerminalState => return self.fields.get(i).winner().?,
            error.NotResolved => return error.NotResolved,
        };
        return self.sample_until_winner(rng, self.game_tree.items(.field)[next_node_idx]);
    }

    pub fn p_win(self: *const Battle, rng: std.Random, p: u1, i: FieldIndex, n_samples: u64) !u64 {
        var n_win: u64 = 0;
        for (0..n_samples) |_| {
            if (p == try self.sample_until_winner(rng, i)) {
                n_win += 1;
            }
        }
        return n_win;
    }
};

// pub const Type = enum { normal, fighting, flying, poison, ground, rock, bug, ghost, steel, fire, water, grass, electric, psychic, ice, dragon, dark, fairy, typeless, stellar };

// pub const Category = enum {
//     physical,
//     special,
//     status,
// };

const FieldData = struct {
    children: u32 = 0,
    len: u32 = 0,
};

pub const Field = struct {
    pokes: [2]Status,

    fn apply_outcome(self: Field, target: u1, new: Status) Field {
        var result = self;
        result.pokes[target] = new;
        return result;
    }
    pub fn num_actions(self: Field, actor: u1) u8 {
        var total: u8 = 0;
        for (self.pokes[actor].base.moves, self.pokes[actor].pp) |m, pp| {
            if (m != null and pp > 0) total += 1;
        }
        assert(total > 0); // THIS IS PROBABLY WRONG BUT I WANT IT FOR NOW
        return total;
    }

    pub fn possible_outcomes(self: Field, move_user: u1, move_idx: u2, buf: Battle.D) !Battle.D.Const {
        var outcomes = buf.list();
        errdefer assert(outcomes.slice.len == 0); // buffer is unmodified in the case of an error
        const move_target = 1 - move_user;
        var user = self.pokes[move_user];
        user.pp[move_idx] -= 1;
        const field = self.apply_outcome(move_user, user);
        const move = user.base.moves[move_idx].?;
        const target = field.pokes[move_target];
        switch (move) {
            .power => |power| {
                const no_crit_p_dead, const no_crit = try target.receive_attack(
                    user.base.level,
                    user.get_stat(.atk),
                    power,
                    .{ .crit = false },
                    .{ .stab = false, .type = 0 },
                );

                if (no_crit_p_dead == 1.0) { // guaranteed death
                    outcomes.appendAssumeCapacity(.{
                        .p = 1.0,
                        .v = field.apply_outcome(move_target, no_crit),
                    });
                    return outcomes.slice.asConst();
                }
                const crit_p_dead, const crit = try target.receive_attack(
                    user.base.level,
                    user.get_stat_no_drops(.atk),
                    power,
                    .{ .crit = true },
                    .{ .stab = false, .type = 0 },
                );
                if (no_crit_p_dead > 0.0) {
                    assert(crit_p_dead > 0.0);
                    const p_dead = (crit_p_dead + 23.0 * no_crit_p_dead) / 24.0;
                    outcomes.appendAssumeCapacity(.{
                        .p = p_dead,
                        .v = field.apply_outcome(move_target, no_crit.dead()),
                    });

                    if (crit_p_dead < 1.0) {
                        outcomes.appendAssumeCapacity(.{
                            .p = (1.0 - crit_p_dead) / 24.0,
                            .v = field.apply_outcome(move_target, crit),
                        });
                    }
                    outcomes.appendAssumeCapacity(.{
                        .p = 1.0 - (1.0 + 23.0 * no_crit_p_dead) / 24.0,
                        .v = field.apply_outcome(move_target, no_crit),
                    });
                } else {
                    outcomes.appendAssumeCapacity(.{
                        .p = 23.0 / 24.0,
                        .v = field.apply_outcome(move_target, no_crit),
                    });

                    if (crit_p_dead == 0.0 or crit_p_dead == 1.0) {
                        outcomes.appendAssumeCapacity(.{
                            .p = 1.0 / 24.0,
                            .v = field.apply_outcome(move_target, crit),
                        });
                    } else {
                        outcomes.appendAssumeCapacity(.{
                            .p = crit_p_dead / 24.0,
                            .v = field.apply_outcome(move_target, crit.dead()),
                        });
                        outcomes.appendAssumeCapacity(.{
                            .p = (1.0 - crit_p_dead) / 24.0,
                            .v = field.apply_outcome(move_target, crit),
                        });
                    }
                }
            },
            .stat_modification => |stat_modification| {
                const new_target = target.receive_stat_modification(stat_modification);
                outcomes.appendAssumeCapacity(.{
                    .p = 1.0,
                    .v = field.apply_outcome(move_target, new_target),
                });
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

    pub fn format(field: @This(), writer: *std.Io.Writer) std.Io.Writer.Error!void {
        for (field.pokes) |p| {
            try writer.print("{}-{} / {}\t{f}\t{any}\n", .{ p.min_remaining_hp, p.max_remaining_hp, p.base.max_hp, p.healthbar(), p.pp });
        }
    }
};

test {
    std.testing.refAllDecls(@This());
}
