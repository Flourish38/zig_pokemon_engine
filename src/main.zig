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
    var bulbasaur = Pokemon.init(21, 11, 11, 11, 5);
    var charmander = Pokemon.init(20, 11, 10, 13, 5);

    var bulbasaur_wins: f64 = 0;
    var charmander_wins: f64 = 0;
    var p_remaining: f64 = 1;
    while (true) {
        if (try bulbasaur.receive_attack(charmander.level, charmander.atk, 40, .{}, .{ .stab = false, .type = 0 })) {
            charmander_wins += p_remaining * bulbasaur.p_dead();
            p_remaining = 1 - (bulbasaur_wins + charmander_wins);
        }
        if (bulbasaur.max_remaining_hp == 0) break;
        if (try charmander.receive_attack(bulbasaur.level, bulbasaur.atk, 40, .{}, .{ .stab = false, .type = 0 })) {
            bulbasaur_wins += p_remaining * charmander.p_dead();
            p_remaining = 1 - (bulbasaur_wins + charmander_wins);
        }
        if (charmander.max_remaining_hp == 0) break;
    }
    std.debug.print("Bulbasaur: {d}\t Charmander: {d}\n", .{ bulbasaur_wins, charmander_wins });
}
