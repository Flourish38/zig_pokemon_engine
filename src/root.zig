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
        actions: [2]u2,
        field: FieldIndex,
        p: f64,
    };

    alloc: Allocator,
    game_tree: std.MultiArrayList(GameTreeNode),
    fields: CacheMap(Field, FieldData, FieldIndex),
    // unprocessed: std.ArrayList(u32),

    pub fn init(alloc: Allocator, pokes: *const [2]pokemon.Pokemon) !Battle {
        var fields = CacheMap(Field, FieldData, FieldIndex).empty;
        try fields.data.ensureUnusedCapacity(alloc, 30);
        const game_tree = std.MultiArrayList(GameTreeNode).empty;
        // const unprocessed = std.ArrayList(u32).empty;
        var result = Battle{ .alloc = alloc, .fields = fields, .game_tree = game_tree };
        try result.add_node(1.0, .{ 0, 0 }, .{ .pokes = .{ pokes[0].instantiate(), pokes[1].instantiate() } });
        return result;
    }

    fn add_node(self: *Battle, p: f64, actions: [2]u2, field: Field) !void {
        const initial_count = self.fields.count();
        const index = try self.fields.add(self.alloc, field);
        errdefer self.fields.undo(initial_count);
        // const i = self.game_tree.len;
        try self.game_tree.append(self.alloc, .{ .field = index, .p = p, .actions = actions });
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
        if (field.winner()) |_| return; // nothing to do, game's over.

        // undo in case of error
        const initial_count = self.fields.count();
        const initial_game_tree_len = self.game_tree.len;
        errdefer self.fields.undo(initial_count);
        errdefer self.game_tree.len = initial_game_tree_len;

        for (0..4) |a0| {
            for (0..4) |a1| {
                if (field.pokes[0].base.moves[a0] != null and field.pokes[0].pp[a0] > 0 and field.pokes[1].base.moves[a1] != null and field.pokes[1].pp[a1] > 0) {
                    try self.resolve_turn(field, .{ @intCast(a0), @intCast(a1) });
                }
            }
        }

        const field_data_mut = self.fields.getValuePtr(i);
        field_data_mut.children = @intCast(initial_game_tree_len);
        field_data_mut.len = @intCast(self.game_tree.len - initial_game_tree_len);
    }

    fn resolve_turn(self: *Battle, field: Field, actions: [2]u2) !void {
        if (field.pokes[1].get_stat(.spe) == field.pokes[0].get_stat(.spe)) return error.SpeedTie;
        const goes_first: u1 = if (field.pokes[0].get_stat(.spe) > field.pokes[1].get_stat(.spe)) 0 else 1;

        var first_buf: D.Array(3) = undefined;
        const first_outcomes = try field.possible_outcomes(goes_first, actions[goes_first], first_buf.slice());
        for (first_outcomes.items(.v), first_outcomes.items(.p)) |outcome, outcome_p| {
            if (outcome.winner()) |_| { // if the game is over, the other pokemon doesn't need to take its turn and it doesn't need to go in the queue
                try self.add_node(outcome_p, actions, outcome);
            } else {
                var second_buf: D.Array(3) = undefined;
                const second_outcomes = try outcome.possible_outcomes(1 - goes_first, actions[1 - goes_first], second_buf.slice());
                for (second_outcomes.items(.v), second_outcomes.items(.p)) |result, result_p| {
                    try self.add_node(outcome_p * result_p, actions, result);
                }
            }
        }
    }

    pub fn deinit(self: *Battle) void {
        self.game_tree.deinit(self.alloc);
        self.fields.deinit(self.alloc);
    }

    const Formatter = struct {
        fields: *const Battle,
        i: u32,

        pub fn format(f: Formatter, writer: *std.Io.Writer) !void {
            const node = f.fields.game_tree.get(f.i);
            const field = f.fields.fields.get(node.field);
            if (node.parent != f.i) {
                // const parent_node = f.fields.game_tree.get(node.parent);
                try writer.print("{f}\n{d} -> {d}:\t{d}\n", .{ f.fields.formatter(node.parent), node.parent, f.i, node.p });
            }

            for (field.pokes) |p| {
                try writer.print("{}-{} / {}\t{f}\n", .{ p.min_remaining_hp, p.max_remaining_hp, p.base.max_hp, p.healthbar() });
            }
            // try writer.print("{d}:\t{d}\n", .{ f.i, node.p });
        }
    };

    pub fn formatter(self: *const Battle, i: u32) Formatter {
        return .{ .fields = self, .i = i };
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
        var total = 0;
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
            try writer.print("{}-{} / {}\t{f}\n", .{ p.min_remaining_hp, p.max_remaining_hp, p.base.max_hp, p.healthbar() });
        }
    }
};

test {
    std.testing.refAllDecls(@This());
}
