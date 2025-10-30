const std = @import("std");
pub const pokemon = @import("pokemon.zig");
pub const common = @import("common.zig");
pub const move_effects = @import("move_effects.zig");
const Status = pokemon.Status;
const MultiSlice = @import("multi_slice.zig").MultiSlice;
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const CacheSet = common.CacheSet;

pub const Battle = struct {
    const Entry = struct {
        p: f64,
        v: Field,
    };
    const D = MultiSlice(Entry);
    const FieldIndex = CacheSet(Field, u32).Index;

    const GameTreeNode = struct {
        parent: u32,
        field: FieldIndex,
        p: f64,
    };

    alloc: Allocator,
    game_tree: std.MultiArrayList(GameTreeNode),
    fields: CacheSet(Field, u32),
    unprocessed: std.ArrayList(u32),

    pub fn init(alloc: Allocator, pokes: *const [2]pokemon.Pokemon) !Battle {
        const fields = CacheSet(Field, u32).empty;
        const game_tree = std.MultiArrayList(GameTreeNode).empty;
        const unprocessed = std.ArrayList(u32).empty;
        var result = Battle{ .alloc = alloc, .fields = fields, .unprocessed = unprocessed, .game_tree = game_tree };
        try result.add_node(0, 1.0, .{ .pokes = .{ pokes[0].instantiate(), pokes[1].instantiate() } });
        return result;
    }

    fn add_node(self: *Battle, parent: u32, p: f64, field: Field) !void {
        const initial_count = self.fields.count();
        const index = try self.fields.add(self.alloc, field);
        errdefer self.fields.undo(initial_count);
        const i = self.game_tree.len;
        try self.game_tree.append(self.alloc, .{ .parent = parent, .field = index, .p = p });
        errdefer self.game_tree.len -= 1;
        if (field.winner()) |_| {} else {
            try self.unprocessed.append(self.alloc, @intCast(i));
        }
    }

    pub fn resolve_turn(self: *Battle, i: u32, actions: [2]u2) !void {
        // undo in case of error
        const initial_count = self.fields.count();
        const initial_game_tree_len = self.game_tree.len;
        errdefer self.fields.undo(initial_count);
        errdefer self.undo(initial_game_tree_len);

        const node = self.game_tree.get(i);
        const field = self.fields.get(node.field);
        if (field.pokes[1].get_stat(.spe) == field.pokes[0].get_stat(.spe)) return error.SpeedTie;
        const goes_first: u1 = if (field.pokes[0].get_stat(.spe) > field.pokes[1].get_stat(.spe)) 0 else 1;

        var first_buf: D.Array(3) = undefined;
        const first_outcomes = try field.possible_outcomes(goes_first, actions[goes_first], first_buf.slice());
        for (first_outcomes.items(.v), first_outcomes.items(.p)) |outcome, outcome_p| {
            const p = node.p * outcome_p;
            if (outcome.winner()) |_| { // if the game is over, the other pokemon doesn't need to take its turn and it doesn't need to go in the queue
                try self.add_node(i, p, outcome);
            } else {
                var second_buf: D.Array(3) = undefined;
                const second_outcomes = try outcome.possible_outcomes(1 - goes_first, actions[1 - goes_first], second_buf.slice());
                for (second_outcomes.items(.v), second_outcomes.items(.p)) |result, result_p| {
                    try self.add_node(i, p * result_p, result);
                }
            }
        }
    }

    fn undo(self: *Battle, target_game_tree_len: usize) void {
        while (self.game_tree.len > target_game_tree_len) {
            _ = self.game_tree.pop();
            if (common.last(self.unprocessed.items) == self.game_tree.len) {
                _ = self.unprocessed.pop();
            }
        }
    }

    pub fn p_win(self: Battle, winner: u1) f64 {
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

    pub fn deinit(self: *Battle) void {
        self.unprocessed.deinit(self.alloc);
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
                const parent_node = f.fields.game_tree.get(node.parent);
                try writer.print("{f}\n{d} -> {d}:\t{d}\n", .{ f.fields.formatter(node.parent), node.parent, f.i, node.p / parent_node.p });
            }

            for (field.pokes) |p| {
                try writer.print("{}-{} / {}\t{f}\n", .{ p.min_remaining_hp, p.max_remaining_hp, p.base.max_hp, p.healthbar() });
            }
            try writer.print("{d}:\t{d}\n", .{ f.i, node.p });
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
                var no_crit = try target.receive_attack(user.base.level, user.get_stat(.atk), power, .{ .crit = false }, .{ .stab = false, .type = 0 });
                const no_crit_p_dead = no_crit.p_dead();
                if (no_crit_p_dead == 1.0) {
                    outcomes.appendAssumeCapacity(.{ .p = 1.0, .v = field.apply_outcome(move_target, no_crit) });
                    return outcomes.slice.asConst();
                }
                var crit = try target.receive_attack(user.base.level, user.get_stat_no_drops(.atk), power, .{ .crit = true }, .{ .stab = false, .type = 0 });
                const crit_p_dead = crit.p_dead();
                if (no_crit_p_dead > 0.0) {
                    assert(crit_p_dead > 0.0);
                    const p_dead = (crit_p_dead + 23.0 * no_crit_p_dead) / 24.0;
                    outcomes.appendAssumeCapacity(.{ .p = p_dead, .v = field.apply_outcome(move_target, no_crit.dead()) });

                    if (crit_p_dead < 1.0) {
                        outcomes.appendAssumeCapacity(.{ .p = (1.0 - crit_p_dead) / 24.0, .v = field.apply_outcome(move_target, crit) });
                    }
                    outcomes.appendAssumeCapacity(.{ .p = 1.0 - (1.0 + 23.0 * no_crit_p_dead) / 24.0, .v = field.apply_outcome(move_target, no_crit) });
                } else {
                    outcomes.appendAssumeCapacity(.{ .p = 23.0 / 24.0, .v = field.apply_outcome(move_target, no_crit) });

                    if (crit_p_dead == 0.0 or crit_p_dead == 1.0) {
                        outcomes.appendAssumeCapacity(.{ .p = 1.0 / 24.0, .v = field.apply_outcome(move_target, crit) });
                    } else {
                        outcomes.appendAssumeCapacity(.{ .p = crit_p_dead / 24.0, .v = field.apply_outcome(move_target, crit.dead()) });
                        outcomes.appendAssumeCapacity(.{ .p = (1.0 - crit_p_dead) / 24.0, .v = field.apply_outcome(move_target, crit) });
                    }
                }
            },
            .stat_modification => |stat_modification| {
                const new_target = target.receive_stat_modification(stat_modification);
                outcomes.appendAssumeCapacity(.{ .p = 1.0, .v = field.apply_outcome(move_target, new_target) });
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

test {
    std.testing.refAllDecls(@This());
}
