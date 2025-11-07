const std = @import("std");
const poke = @import("zig_pokemon_engine");
const Pokemon = poke.pokemon.Pokemon;
const Move = poke.move_effects.Move;
const assert = std.debug.assert;

var prng = std.Random.DefaultPrng.init(0);
var rng = prng.random();

pub fn print_slice(slice: []u32) void {
    std.debug.print(".{{", .{});
    for (slice) |x| {
        std.debug.print("{d}, ", .{x});
    }
    std.debug.print("\x08\x08}}\n", .{});
}

pub fn main() !void {
    var gpa: std.heap.GeneralPurposeAllocator(.{}) = .init;
    const alloc = gpa.allocator();
    defer assert(gpa.deinit() == .ok);

    const tackle: Move = .{ .pp = 35, .effect = .{ .power = 40 } };
    const scratch: Move = .{ .pp = 35, .effect = .{ .power = 40 } };
    const growl: Move = .{ .pp = 6, .effect = .{ .stat_modification = .{ .stat = .atk, .modifier = @enumFromInt(-1) } } };
    const leer: Move = .{ .pp = 6, .effect = .{ .stat_modification = .{ .stat = .def, .modifier = @enumFromInt(-1) } } };

    const bulbasaur = Pokemon.init(21, 11, 11, 11, 5, .{ tackle, growl, null, null });
    const charmander = Pokemon.init(20, 11, 10, 13, 5, .{ scratch, leer, null, null });
    // pretend charmander learns leer

    const pokes: [2]Pokemon = .{ bulbasaur, charmander };

    var battle = try poke.Battle.init(alloc, &pokes);
    defer battle.deinit();

    var count: u64 = 0;
    while (battle.unprocessed.pop()) |i| {
        if (count % 10000 == 0) {
            // std.debug.print("{d}\t{d}\t{d}\n", .{ battle.fields.count(), battle.game_tree.len, battle.unprocessed.items.len });
        }
        try battle.resolve_node(i);
        count += 1;
    }

    var max_p: f64 = 0.0;
    var max_idx: u32 = 0;

    const gt_slice = battle.game_tree.slice();
    for (gt_slice.items(.field), gt_slice.items(.p), 0..) |index, p, i| {
        const field = battle.fields.get(index);
        if (p > max_p) {
            if (field.winner()) |_| {
                max_p = p;
                max_idx = @intCast(i);
            }
        }
    }

    std.debug.print("{f}", .{battle.formatter(max_idx)});

    // const bulbasaur_wins = battle.p_win(0);
    // const charmander_wins = battle.p_win(1);
    // std.debug.print("{d}\tBulbasaur: {d}\t Charmander: {d}\t\tTotal: {d}\n", .{ battle.fields.count(), bulbasaur_wins, charmander_wins, bulbasaur_wins + charmander_wins });
    std.debug.print("{d}\t{d}\t{d}\n", .{ battle.fields.count(), battle.game_tree.len, battle.unprocessed.items.len });
    var total_len: u64 = 0;
    for (battle.fields.data.entries.items(.value)) |fd| {
        total_len += fd.len;
    }
    std.debug.print("{d}\n", .{total_len});
}
