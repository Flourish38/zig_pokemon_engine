const std = @import("std");
const poke = @import("zig_pokemon_engine");
const Pokemon = poke.pokemon.Pokemon;
const MoveEffect = poke.move_effects.MoveEffect;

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
    defer _ = gpa.deinit();

    const tackle: MoveEffect = .{ .power = 40 };
    // const scratch: poke.MoveEffect = .{ .power = 40 };
    const growl: MoveEffect = .{ .stat_modification = .{ .stat = .atk, .modifier = @enumFromInt(-1) } };

    const bulbasaur = Pokemon.init(21, 11, 11, 11, 5, .{ tackle, null, null, null });
    const charmander = Pokemon.init(20, 11, 10, 13, 5, .{ growl, null, null, null });

    const pokes: [2]Pokemon = .{ bulbasaur, charmander };

    var fields = try poke.Battle.init(alloc, &pokes);
    defer fields.deinit(alloc);

    while (fields.unprocessed.pop()) |i| {
        try fields.resolve_turn(alloc, i, .{ 0, 0 });
    }

    var max_p: f64 = 0.0;
    var max_idx: u32 = 0;

    const gt_slice = fields.game_tree.slice();
    for (gt_slice.items(.field), gt_slice.items(.p), 0..) |index, p, i| {
        const field = fields.fields.get(index);
        if (p > max_p) {
            if (field.winner()) |_| {
                max_p = p;
                max_idx = @intCast(i);
            }
        }
    }

    std.debug.print("{f}", .{fields.formatter(max_idx)});

    const bulbasaur_wins = fields.p_win(0);
    const charmander_wins = fields.p_win(1);
    std.debug.print("{d}\tBulbasaur: {d}\t Charmander: {d}\t\tTotal: {d}\n", .{ fields.fields.count(), bulbasaur_wins, charmander_wins, bulbasaur_wins + charmander_wins });
}
