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

    // var min_p: f64 = 1.0;
    var n: usize = 0;
    outer: for (fields.fields.items) |field| {
        if (field.pokes[0].attack_history.data[0].base != 5 or field.pokes[1].attack_history.data[0].base != 5)
            continue;
        for (1..3) |j| {
            if (field.pokes[0].attack_history.data[j].base != 7 or field.pokes[1].attack_history.data[j].base != 7)
                continue :outer;
        }
        n += 1;
        std.debug.print("{d}x  {d}\n{any}\n{any}\n", .{ n, field.p, field.pokes[0].attack_history.attacks(), field.pokes[1].attack_history.attacks() });
    }
    // var n_min_p: u32 = 0;
    // for (fields.fields.items) |field| {
    //     if (field.p < min_p * 1.0625) {
    //         n_min_p += 1;
    //     }
    // }

    // std.debug.print("{d}x  ", .{ n, min_field.p, min_field.pokes[0].attack_history.attacks(), min_field.pokes[1].attack_history.attacks() });

    const bulbasaur_wins = fields.p_win(0);
    const charmander_wins = fields.p_win(1);
    std.debug.print("Bulbasaur: {d}\t Charmander: {d}\t\tTotal: {d}\n", .{ bulbasaur_wins, charmander_wins, bulbasaur_wins + charmander_wins });
}
