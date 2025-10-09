const std = @import("std");
const assert = std.debug.assert;

pub fn Distribution(F: type) type {
    return struct {
        ps: []F,

        pub const empty: @This() = .{ .ps = &.{} };

        pub fn Of(T: type) type {
            return struct {
                probabilities: Distribution(F),
                values: [*]T,

                pub const empty: @This() = .{ .probabilities = .empty, .values = &.{} };

                pub fn ps(self: @This()) []F {
                    return self.probabilities.ps;
                }

                pub fn vs(self: @This()) []T {
                    return self.values[0..self.probabilities.ps.len];
                }

                pub fn Array(n: comptime_int) type {
                    return struct {
                        probabilities: Distribution(F).Array(n),
                        values: [n]T,

                        pub const undef: @This() = .{ .probabilities = .undef, .values = undefined };

                        pub fn slice(self: *@This()) Of(T) {
                            return .{ .probabilities = self.probabilities.slice(), .values = &self.values };
                        }

                        pub fn sliceTo(self: *@This(), len: usize) Of(T) {
                            return .{ .probabilities = self.probabilities.sliceTo(len), .values = &self.values };
                        }
                    };
                }

                pub const List = struct {
                    dist: Distribution(F).Of(T),
                    capacity: usize,

                    pub fn add(self: *@This(), p: F, v: T) void {
                        if (self.capacity == 0) {
                            self.dist.probabilities.ps.len += 1;
                            return;
                        }
                        const length = self.dist.probabilities.ps.len;
                        assert(length < self.capacity);
                        self.dist.probabilities.ps.len += 1;
                        self.dist.probabilities.ps.ptr[length] = p;
                        self.dist.values[length] = v;
                    }

                    pub fn complete(self: *@This(), v: T) F {
                        if (@typeInfo(F) != .float and @typeInfo(F) != .comptime_float) {
                            @compileError("complete only supports Distributions of floats");
                        }
                        const p = self.dist.probabilities.remaining();
                        self.add(p, v);
                        return p;
                    }

                    pub fn len(self: @This()) usize {
                        return self.dist.probabilities.ps.len;
                    }
                };

                pub fn list(self: @This()) List {
                    var result = List{ .dist = self, .capacity = self.probabilities.ps.len };
                    result.dist.probabilities.ps.len = 0;
                    return result;
                }
            };
        }

        pub fn Array(n: comptime_int) type {
            return struct {
                ps: [n]F,

                pub const undef: @This() = .{ .ps = undefined };

                pub const zeros: @This() = .{ .ps = .{0} ** n };

                pub fn slice(self: *@This()) Distribution(F) {
                    return .{ .ps = &self.ps };
                }

                pub fn sliceTo(self: *@This(), len: usize) Distribution(F) {
                    return .{ .ps = self.ps[0..len] };
                }
            };
        }

        pub const remaining = switch (@typeInfo(F)) {
            .float, .comptime_float => struct {
                fn f(self: Distribution(F)) F {
                    var so_far: F = 0.0;
                    for (self.ps) |p| {
                        so_far += p;
                    }
                    return 1.0 - so_far;
                }
            }.f,
            .int, .comptime_int => struct {
                fn f(self: Distribution(F), total: F) F {
                    if (self.ps.len == 0) {
                        return total;
                    }
                    var should_wrap = total == 0;
                    var whats_left = total;
                    for (self.ps) |p| {
                        if (should_wrap and p != 0) {
                            whats_left -%= p;
                            should_wrap = false;
                        } else {
                            whats_left -= p;
                        }
                    }
                    return if (should_wrap) 1 else whats_left;
                }
            }.f,
            else => struct {
                fn f(_: Distribution(F)) noreturn {
                    @compileError("remaining is only supported for Distributions of floats and ints");
                }
            },
        };
    };
}
