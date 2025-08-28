const std = @import("std");
const zig_pokemon_engine = @import("zig_pokemon_engine");

pub fn main() !void {
    // Prints to stderr, ignoring potential errors.
    zig_pokemon_engine.print_attack(zig_pokemon_engine.full_attack(50, 110, 158, 105, &.{0.75}, &.{1.5}));
}
