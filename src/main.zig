const std = @import("std");
const poke = @import("zig_pokemon_engine");
const PokeInt = poke.PokeInt;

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
    // Prints to stderr, ignoring potential errors.

    const min_attack = 30;
    const max_attack = 150;
    const max_hp = 362;
    const max_attacks = max_hp / min_attack + 1;
    std.debug.assert(max_attacks < 16);
    const max_spread = @divFloor(max_hp * 3, 20) + 1 + max_attacks;

    var seed: u64 = 728351;
    while (true) {
        prng.seed(seed);
        seed += 1;
        var attacks: [max_attacks]PokeInt = .{PokeInt.init(0)} ** max_attacks;

        var max_remaining_hp: u64 = max_hp;
        var min_remaining_hp: u64 = max_hp;

        var i: usize = 0;
        while (true) : (i += 1) {
            const attack_damage = PokeInt.init(rng.intRangeAtMost(u16, min_attack, max_attack));
            min_remaining_hp -|= attack_damage.as(u64);
            max_remaining_hp -|= attack_damage.mul_new(0.85).as(u64);
            attacks[i] = attack_damage;
            if (min_remaining_hp > 0) continue; // P(dead) = 0
            if (max_remaining_hp == 0) {
                std.debug.print("{}\tP(dead) = 1\t.{{", .{seed});
                for (attacks[0 .. i + 1]) |attack| {
                    std.debug.print("{d}, ", .{attack.x});
                }
                std.debug.print("\x08\x08}}\n", .{});
                break;
            }
            // P(dead) ∈ (0, 1), need to calculate it
            var surviving: u64 = 1;
            for (attacks[0 .. i + 1]) |attack| {
                surviving += attack.mul_new(0.85).as(u64);
            }
            std.debug.assert(surviving <= max_hp);

            var distribution: [max_spread]u32 = .{0} ** max_spread;
            distribution[max_hp - surviving] = 1;

            var dead: u64 = 0;
            for (attacks[0 .. i + 1]) |attack| {
                dead *= 16; // important!! lol
                const distributed = attack.distribute().as(u64);
                const min_damage = distributed[0];
                var n_min_damage: u32 = 0;
                for (distributed) |damage| {
                    if (damage != min_damage)
                        break;
                    n_min_damage += 1;
                }
                for (distribution, 0..) |p, extra_hp| {
                    if (p == 0) continue;
                    distribution[extra_hp] *= n_min_damage; // This is safe because p is already a copy of distribution[extra_hp]
                    for (distributed[n_min_damage..]) |damage| {
                        const extra_damage = damage - min_damage;
                        if (extra_damage > extra_hp) {
                            dead += p;
                        } else {
                            distribution[extra_hp - extra_damage] += p;
                        }
                    }
                }
                std.debug.print("{d}\t{d}\t", .{ attack.x, dead });
                print_slice(distribution[0 .. max_hp - surviving + 1]);
            }
            std.debug.print("P(dead) = {d}\n", .{@as(f32, @floatFromInt(dead)) / @exp2(@as(f32, @floatFromInt(4 * (i + 1))))});
        }
    }
}
