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
    var gpa = std.heap.GeneralPurposeAllocator(.{}).init;
    const allocator = gpa.allocator();

    const min_attack = 30;
    const max_attack = 150;
    const max_hp = 362;
    const ctx: poke.AttackContext = .{ .type = 0, .stab = true };
    // const max_attacks = max_hp / PokeInt.init(min_attack).min_damage(ctx).as(u16) + 1;
    // std.debug.assert(max_attacks <= 8);

    // var seed: u64 = 728351; // stab=false, doesn't fit in u32
    // var seed: u64 = 2731; // stab=false, does too many attacks
    var seed: u64 = 7461945; // stab=true, does too many attacks
    // var seed: u64 = 0;
    var had_sometimes_dead: u64 = 0;
    while (true) : (seed += 1) {
        // if (seed % 1 == 0) {
        //     std.debug.print("{d}:\t{d}\n", .{ seed, had_sometimes_dead });
        // }
        prng.seed(seed);
        var attacks: poke.AttackHistory = .empty();

        var max_remaining_hp: u64 = max_hp;
        var min_remaining_hp: u64 = max_hp;
        var was_sometimes_dead: bool = false;
        while (true) {
            const attack_damage = PokeInt.init(rng.intRangeAtMost(u16, min_attack, max_attack));
            min_remaining_hp -|= attack_damage.max_damage(ctx).as(u64);
            max_remaining_hp -|= attack_damage.min_damage(ctx).as(u64);
            // check this before adding the attack, if guaranteed to die then no need to possibly fail
            if (max_remaining_hp == 0) {
                std.debug.print("{}\tP(dead) = 1\t.{{", .{seed});
                for (attacks.attacks()) |attack| {
                    std.debug.print("{d}, ", .{attack.base});
                }
                std.debug.print("{d}}}\n", .{attack_damage.x});
                break;
            }
            try attacks.add(attack_damage.as_attack(ctx));
            if (min_remaining_hp > 0) continue; // P(dead) = 0

            // P(dead) ∈ (0, 1), need to calculate it
            was_sometimes_dead = true;

            var surviving: u64 = 1;
            for (attacks.attacks()) |attack| {
                surviving += attack.min_damage().as(u64);
            }
            std.debug.assert(surviving <= max_hp);

            const margin = max_hp - surviving;

            var distribution = try allocator.alloc(u32, margin + 1);
            defer allocator.free(distribution);
            @memset(distribution, 0);
            distribution[margin] = 1;

            var dead: u64 = 0;
            for (attacks.attacks()) |attack| {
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
                std.debug.print("{d}\t{d}\t", .{ attack.base, dead });
                print_slice(distribution);
            }
            std.debug.print("P(dead) = {d}\n", .{@as(f32, @floatFromInt(dead)) / @exp2(@as(f32, @floatFromInt(4 * (attacks.len))))});
        }
        if (was_sometimes_dead) had_sometimes_dead += 1;
    }
    std.debug.print("{d} / {d}\n", .{ had_sometimes_dead, seed });

    try std.testing.expect(gpa.deinit() == .ok);
}
