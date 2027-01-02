//! # ZRegex Data Structures
//! This module contains generalized data structures.
const std = @import("std");
const core_types = @import("core_types.zig");

/// A type-parameterized stack data structure with some pointer manipulation methods.
pub fn Stack(T: type) type {
    return struct {
        data: []T,
        size: usize,
        allocator: std.mem.Allocator,
        /// Initializes the stack with a starting capacity of 4 elements.
        pub fn init(allocator: std.mem.Allocator) !Stack(T) {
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
        /// Returns the length of memory the stack contains.
        pub fn len(self: *const @This()) usize { 
            return self.data.len;
        }
        /// Returns how many elements the stack currently contains.
        pub fn elementCount(self: *const @This()) usize { 
            return self.size;
        }
        /// Deinitializes the stack's memory.
        pub fn deinit(self: *const @This()) void {
            self.allocator.free(self.data);
        }
        /// Pushes an item onto the stack.
        pub fn push(self: *@This(), item: T) !void {
            if (self.size >= self.data.len / 2) { // Dynamic doubling of array.
                self.data = try self.allocator.realloc(self.data, self.data.len * 2);
            }
            self.data[self.size] = item;
            self.size += 1;
        }
        /// Pops an item off of the stack and returns it.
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
        /// Pops an item off of the stack without returning the item.
        pub fn trimTop(self: *@This()) !void {
            _ = try self.pop();
        }
        /// Returns the item at the top of the stack without popping it.
        pub fn peek(self: *const @This()) !T {
            if (self.size == 0) {
                return core_types.MatchError.EmptyStack;
            }
            return try self.fetchAtIndex(self.size - 1);
        }
        /// Returns a pointer to the item at the top of the stack without popping it.
        pub fn peekPtr(self: *@This()) !*T {
            if (self.size == 0) {
                return core_types.MatchError.EmptyStack;
            }
            return try self.fetchPtrAtIndex(self.size - 1);
        }
        /// Indexes into the stack and returns a pointer to the item present there.
        pub fn fetchPtrAtIndex(self: *@This(), index: usize) !*T {
            if (index >= self.size) {
                return core_types.MatchError.OutOfBoundsStack;
            }
            return &self.data[index];
        }
        /// Indexes into the stack and returns the item present there.
        pub fn fetchAtIndex(self: *const @This(), index: usize) !T {
            if (index >= self.size) {
                return core_types.MatchError.OutOfBoundsStack;
            }
            return self.data[index];
        }
        /// Returns true if the stack currently contains data and false otherwise.
        pub fn hasItem(self: *@This()) bool {
            return self.size > 0;
        }
    };
}
