const std = @import("std");
const core_types = @import("core_types.zig");

pub fn Stack(T: type) type {
    return struct {
        data: []T,
        size: usize,
        allocator: std.mem.Allocator,
        pub fn init(allocator: anytype) !Stack(T) {
            return .{
                .data = try allocator.alloc(T, 4),
                .size = 0,
                .allocator = allocator,
            };
        }
        /// Duplicates the stack with the same allocator the stack was made from.
        pub fn dupe(self: *const @This()) !@This() {
            return .{
                .data = try self.allocator.dupe(T, self.data),
                .size = self.size,
                .allocator = self.allocator,
            };
        }
        pub fn len(self: *const @This()) usize { // Returns the length of memory the stack contains.
            return self.data.len;
        }
        pub fn elementCount(self: *const @This()) usize { // Returns how many elements are in the stack currently.
            return self.size;
        }
        pub fn deinit(self: *const @This()) void {
            self.allocator.free(self.data);
        }
        pub fn push(self: *@This(), item: T) !void {
            if (self.size >= self.data.len / 2) { // Dynamic doubling of array.
                self.data = try self.allocator.realloc(self.data, self.data.len * 2);
            }
            self.data[self.size] = item;
            self.size += 1;
        }
        pub fn pop(self: *@This()) !T {
            if (self.size == 0) {
                return core_types.MatchError.EmptyStack;
            }
            self.size -= 1;
            const ret: T = self.data[self.size];
            if (self.size <= self.data.len / 4) { // Dynamic halving of array.
                self.data = try self.allocator.realloc(self.data, self.data.len / 2);
            }
            return ret;
        }
        pub fn trimTop(self: *@This()) !void {
            _ = try self.pop();
        }
        pub fn peek(self: *const @This()) !T {
            if (self.size == 0) {
                return core_types.MatchError.EmptyStack;
            }
            return try self.fetchAtIndex(self.size - 1);
        }
        pub fn peekPtr(self: *@This()) !*T {
            if (self.size == 0) {
                return core_types.MatchError.EmptyStack;
            }
            return try self.fetchPtrAtIndex(self.size - 1);
        }
        pub fn fetchPtrAtIndex(self: *@This(), index: usize) !*T {
            if (index >= self.size) {
                return core_types.MatchError.OutOfBoundsStack;
            }
            return &self.data[index];
        }
        pub fn fetchAtIndex(self: *const @This(), index: usize) !T {
            if (index >= self.size) {
                return core_types.MatchError.OutOfBoundsStack;
            }
            return self.data[index];
        }
        pub fn hasItem(self: *@This()) bool {
            return self.size > 0;
        }
    };
}
