const std = @import("std");
const poke = @import("zig_pokemon_engine");
const Pokemon = poke.Pokemon;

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

    const bulbasaur = Pokemon.init(21, 11, 11, 11, 5);
    const charmander = Pokemon.init(20, 11, 10, 13, 5);

    const tackle: poke.Move = .{ .power = 40 };
    const scratch: poke.Move = .{ .power = 40 };

    var fields = try poke.Fields.init(alloc, .{ .p = 1.0, .pokes = .{ bulbasaur, charmander } });
    defer fields.deinit(alloc);

    while (fields.unprocessed.pop()) |i| {
        try fields.resolve_turn(alloc, i, .{ tackle, scratch });
    }

    var max_p: f64 = 0.0;
    var max_idx: usize = 0;

    for (fields.fields.items, 0..) |field, i| {
        if (field.p > max_p) {
            if (field.winner()) |_| {
                max_p = field.p;
                max_idx = i;
            }
        }
    }
    const max_winning_field = fields.fields.items[max_idx];

    std.debug.print("{d}:  {d}\n{any}\n{any}\n{any}\n", .{ max_idx, max_winning_field.p, max_winning_field.pokes, max_winning_field.pokes[0].attack_history.attacks(), max_winning_field.pokes[1].attack_history.attacks() });

    const bulbasaur_wins = fields.p_win(0);
    const charmander_wins = fields.p_win(1);
    std.debug.print("{d}\tBulbasaur: {d}\t Charmander: {d}\t\tTotal: {d}\n", .{ fields.fields.items.len, bulbasaur_wins, charmander_wins, bulbasaur_wins + charmander_wins });
}
