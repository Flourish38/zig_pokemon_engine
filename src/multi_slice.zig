const std = @import("std");
const assert = std.debug.assert;

// This is a re-implementation of MultiArrayList(T).Slice, but without the `capacity` field.
// It does not own the memory that it points to.
// It can be initialized by passing a struct with a slice or multi-item pointer for each field.
// At least one must be a slice.
pub fn MultiSlice(comptime Elem: type) type {
    if (@typeInfo(Elem) != .@"struct") @compileError("MultiSlice only supports structs");
    return struct {
        ptrs: [fields.len][*]u8,
        len: usize,

        pub const empty: Slice = .{
            .ptrs = undefined,
            .len = 0,
        };

        const Slice = @This();

        pub const Field = std.meta.FieldEnum(Elem);

        const fields = @typeInfo(Elem).@"struct".fields;

        pub fn init(slices: anytype) Slice {
            var len_set: bool = false;
            var output: Slice = undefined;
            inline for (@typeInfo(Field).@"enum".fields) |field_info| {
                const ptr = @field(slices, field_info.name);
                if (@typeInfo(@TypeOf(ptr)) != .pointer) @compileError("MultiSlice init fields must be slices, multi-item pointers, or pointers to arrays");
                const ptr_type = @typeInfo(@TypeOf(ptr)).pointer;
                if (ptr_type.is_const) @compileError("MultiSlice(T).init does not take const pointers, try MultiSlice(T).Const.init instead");
                switch (ptr_type.size) {
                    .many => if (ptr_type.child != @FieldType(Elem, field_info.name)) @compileError("Mismatched field types in MultiSlice init"),
                    .slice => {
                        if (len_set) {
                            assert(ptr.len == output.len);
                        } else {
                            output.len = ptr.len;
                            len_set = true;
                        }
                        if (ptr_type.child != @FieldType(Elem, field_info.name)) @compileError("Mismatched field types in MultiSlice init");
                    },
                    .one => {
                        if (@typeInfo(ptr_type.child) != .array) @compileError("MultiSlice init fields must be slices, multi-item pointers, or pointers to arrays");
                        const array = @typeInfo(ptr_type.child).array;
                        if (len_set) {
                            assert(array.len == output.len);
                        } else {
                            output.len = array.len;
                            len_set = true;
                        }
                    },
                    else => @compileError("MultiSlice init fields must be slices, multi-item pointers, or pointers to arrays"),
                }
                output.ptrs[field_info.value] = @ptrCast(@alignCast(ptr));
            }
            if (!len_set) @compileError("At least one pointer must have a known length when initializing a MultiSlice");
            return output;
        }

        pub fn items(self: Slice, comptime field: Field) []@FieldType(Elem, @tagName(field)) {
            const F = @FieldType(Elem, @tagName(field));
            const byte_ptr = self.ptrs[@intFromEnum(field)];
            const casted_ptr: [*]F = if (@sizeOf(F) == 0)
                undefined
            else
                @ptrCast(@alignCast(byte_ptr));
            return casted_ptr[0..self.len];
        }

        pub fn set(self: *Slice, index: usize, elem: Elem) void {
            inline for (fields, 0..) |field_info, i| {
                self.items(@as(Field, @enumFromInt(i)))[index] = @field(elem, field_info.name);
            }
        }

        pub fn get(self: Slice, index: usize) Elem {
            var result: Elem = undefined;
            inline for (fields, 0..) |field_info, i| {
                @field(result, field_info.name) = self.items(@as(Field, @enumFromInt(i)))[index];
            }
            return result;
        }

        pub fn subslice(s: Slice, off: usize, len: usize) Slice {
            assert(off + len <= s.len);
            var ptrs: [fields.len][*]u8 = undefined;
            inline for (s.ptrs, &ptrs, fields) |in, *out, field| {
                out.* = in + (off * @sizeOf(field.type));
            }
            return .{
                .ptrs = ptrs,
                .len = len,
            };
        }

        // This is potentially unsafe, but I think it's useful.
        pub fn asConst(self: Slice) Const {
            var result: Const = .{ .ptrs = undefined, .len = self.len };
            inline for (0..fields.len) |i| {
                result.ptrs[i] = self.ptrs[i];
            }
            return result;
        }

        pub const Const = struct {
            ptrs: [fields.len][*]const u8,
            len: usize,

            pub const empty: Const = .{
                .ptrs = undefined,
                .len = 0,
            };

            pub fn init(slices: anytype) Const {
                var len_set: bool = false;
                var output: Const = undefined;
                inline for (@typeInfo(Field).@"enum".fields) |field_info| {
                    const ptr = @field(slices, field_info.name);
                    if (@typeInfo(@TypeOf(ptr)) != .pointer) @compileError("MultiSlice init fields must be slices, multi-item pointers, or pointers to arrays");
                    const ptr_type = @typeInfo(@TypeOf(ptr)).pointer;
                    if (!ptr_type.is_const) @compileError("MultiSlice(T).Const.init only takes const pointers, try MultiSlice(T).init instead");
                    switch (ptr_type.size) {
                        .many => if (ptr_type.child != @FieldType(Elem, field_info.name)) @compileError("Mismatched field types in MultiSlice init"),
                        .slice => {
                            if (len_set) {
                                assert(ptr.len == output.len);
                            } else {
                                output.len = ptr.len;
                                len_set = true;
                            }
                            if (ptr_type.child != @FieldType(Elem, field_info.name)) @compileError("Mismatched field types in MultiSlice init");
                        },
                        .one => {
                            if (@typeInfo(ptr_type.child) != .array) @compileError("MultiSlice init fields must be slices, multi-item pointers, or pointers to arrays");
                            const array = @typeInfo(ptr_type.child).array;
                            if (len_set) {
                                assert(array.len == output.len);
                            } else {
                                output.len = array.len;
                                len_set = true;
                            }
                        },
                        else => @compileError("MultiSlice init fields must be slices, multi-item pointers, or pointers to arrays"),
                    }
                    output.ptrs[field_info.value] = @ptrCast(@alignCast(ptr));
                }
                if (!len_set) @compileError("At least one pointer must have a known length when initializing a MultiSlice");
                return output;
            }

            pub fn get(self: Const, index: usize) Elem {
                var result: Elem = undefined;
                inline for (fields, 0..) |field_info, i| {
                    @field(result, field_info.name) = self.items(@as(Field, @enumFromInt(i)))[index];
                }
                return result;
            }

            pub fn items(self: Const, comptime field: Field) []const @FieldType(Elem, @tagName(field)) {
                const F = @FieldType(Elem, @tagName(field));
                const byte_ptr = self.ptrs[@intFromEnum(field)];
                const casted_ptr: [*]const F = if (@sizeOf(F) == 0)
                    undefined
                else
                    @ptrCast(@alignCast(byte_ptr));
                return casted_ptr[0..self.len];
            }

            pub fn subslice(s: Const, off: usize, len: usize) Const {
                assert(off + len <= s.len);
                var ptrs: [fields.len][*]const u8 = undefined;
                inline for (s.ptrs, &ptrs, fields) |in, *out, field| {
                    out.* = in + (off * @sizeOf(field.type));
                }
                return .{
                    .ptrs = ptrs,
                    .len = len,
                };
            }
        };

        pub fn list(self: Slice) List {
            var list_slice = self;
            list_slice.len = 0;
            return .{ .slice = list_slice, .capacity = self.len };
        }

        pub const List = struct {
            slice: Slice,
            capacity: usize,

            const empty: List = .{
                .slice = .empty,
                .capacity = 0,
            };

            pub fn appendAssumeCapacity(self: *List, elem: Elem) void {
                assert(self.slice.len < self.capacity);
                self.slice.len += 1;
                self.slice.set(self.slice.len - 1, elem);
            }
        };

        const sizes = blk: {
            const Data = struct {
                size: usize,
                size_index: usize,
                alignment: usize,
            };
            var data: [fields.len]Data = undefined;
            for (fields, 0..) |field_info, i| {
                data[i] = .{
                    .size = @sizeOf(field_info.type),
                    .size_index = i,
                    .alignment = if (@sizeOf(field_info.type) == 0) 1 else field_info.alignment,
                };
            }
            const Sort = struct {
                fn lessThan(context: void, lhs: Data, rhs: Data) bool {
                    _ = context;
                    return lhs.alignment > rhs.alignment;
                }
            };
            @setEvalBranchQuota(3 * fields.len * std.math.log2(fields.len));
            std.mem.sort(Data, &data, {}, Sort.lessThan);
            var sizes_bytes: [fields.len]usize = undefined;
            var field_indexes: [fields.len]usize = undefined;
            for (data, 0..) |elem, i| {
                sizes_bytes[i] = elem.size;
                field_indexes[i] = elem.size_index;
            }
            break :blk .{
                .bytes = sizes_bytes,
                .fields = field_indexes,
            };
        };

        const size_no_padding = blk: {
            var total: usize = 0;
            for (sizes.bytes) |size| {
                total += size;
            }
            break :blk total;
        };

        pub fn Array(N: comptime_int) type {
            return struct {
                bytes: [size_no_padding * N]u8 align(@alignOf(Elem)),

                pub fn slice(self: *@This()) Slice {
                    var result: Slice = .{
                        .ptrs = undefined,
                        .len = N,
                    };
                    var ptr: [*]u8 = @constCast(&self.bytes);
                    for (sizes.bytes, sizes.fields) |field_size, i| {
                        result.ptrs[i] = ptr;
                        ptr += field_size * N;
                    }
                    return result;
                }

                pub fn sliceConst(self: *const @This()) Const {
                    var result: Const = .{
                        .ptrs = undefined,
                        .len = N,
                    };
                    var ptr: [*]const u8 = &self.bytes;
                    for (sizes.bytes, sizes.fields) |field_size, i| {
                        result.ptrs[i] = ptr;
                        ptr += field_size * N;
                    }
                    return result;
                }
            };
        }
    };
}
