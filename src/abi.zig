// Frontend for zregex dynamic lib containing CABI-compatible functions which call the zregex main library functions.
// The functions in this file are all snake case to match C naming conventions.
// The zregex module can itself be imported into a zig program as well.
const std = @import("std");
const zregex = @import("zregex");
const c_headers = @import("c_headers");

const ZigCIO = union(enum) {
    zig: struct { // Language-native; no callback fn required.
        io: *std.Io.Writer,
    },
    c: struct {
        out_file: *c_headers.FILE,
        callbackFn: *const fn(*const anyopaque, usize, usize, *c_headers.FILE) callconv(.c) usize,
    },
    python: struct {
        callbackFn: *const fn([*]const u8, usize) callconv(.c) usize, // callback is never called with null-termed strings.
    },
    pub fn print(self: *const @This(), comptime fmt: []const u8, args: anytype) !void {
        switch (self.*) {
            .zig => |zig_io| {
                try zig_io.io.print(fmt, args);
            },
            .c => |c_io| {
                const buf = try std.fmt.allocPrint(allocator, fmt, args);
                _ = c_io.callbackFn(@ptrCast(buf.ptr), @sizeOf(u8), buf.len, c_io.out_file);
                allocator.free(buf);
            },
            .python => |py_io| {
                const buf = try std.fmt.allocPrint(allocator, fmt, args);
                _ = py_io.callbackFn(@ptrCast(buf.ptr), buf.len);
                allocator.free(buf);
            }
        }
    }
};

var io_ref: ?ZigCIO = null;
var gpa = std.heap.DebugAllocator(.{}){};
const allocator = gpa.allocator();

const BytecodeHandle = ?*opaque {}; // All translate to void * values in C header.
const PatternHandle = ?*opaque {};

fn CStyleOptional(T: type) type {
    return extern struct {
        value: T,
        present: bool,
    };
}

pub const Match = extern struct { // CABI-compatible reconstruction of zregex match struct with opaque pattern handle and char **groups.
    groups: [*]?[*:0]const u8,
    pattern_ptr: PatternHandle,
    group_count: usize,
    pub fn nameIndex(self: *const @This(), name: []const u8) ?[*:0]const u8 {
        if (@as(*zregex.Pattern, @ptrCast(@alignCast(self.pattern_ptr))).nameToId(name)) |id| {
            return self.groups[id];
        }
        return null;
    }
    pub fn idIndex(self: *const @This(), id: usize) ?[*:0]const u8 {
        return self.groups[id];
    }
};

pub const MultiMatch = extern struct {
    matches: [*]*Match,
    len: usize,
};

// Internal functions.
fn to_c_match(match_item: ?zregex.Match, pat: *zregex.Pattern) ?*Match {
    if (match_item) |_| {} else {
        return null;
    }
    const allocation = allocator.create(Match) catch {
        return null;
    };
    const grp_alloc = allocator.alloc(?[*:0]const u8, match_item.?.groups.len) catch {
        allocator.destroy(allocation);
        return null;
    };
    const grp_ptr: [*]?[*:0]const u8 = @ptrCast(grp_alloc.ptr); // Re-slice into c-ready string slices.
    for (match_item.?.groups, 0..) |grp, i| {
        grp_ptr[i] = @ptrCast(grp); // Reuse groups allocated in VM.
    }
    allocator.free(match_item.?.groups); // Don't deinit(); reuse the groups.
    allocation.* = Match{ .groups = grp_ptr, .group_count = match_item.?.groups.len, .pattern_ptr = @ptrCast(pat) };
    return allocation;
}

fn to_c_multi_match(match_container: ?[]zregex.Match, pat: *zregex.Pattern) ?*MultiMatch {
    if (match_container) |_| {} else {
        return null;
    }
    const new_arr: [*]*Match = (allocator.alloc(*Match, match_container.?.len) catch {
        return null;
    }).ptr;
    for (match_container.?, 0..) |match, i| {
        const item = to_c_match(match, pat);
        if (item) |_| {} else {
            for (0..i) |j| {
                zregex_destroy_match(new_arr[j]);
            }
            allocator.free(new_arr[0..match_container.?.len]);
            return null;
        }
        new_arr[i] = item.?;
    }
    const allocation = allocator.create(MultiMatch) catch {
        for (new_arr, 0..match_container.?.len) |item, _| {
            zregex_destroy_match(item);
        }
        allocator.free(new_arr[0..match_container.?.len]);
        return null;
    };
    allocation.* = .{ .len = match_container.?.len, .matches = new_arr};
    return allocation;
}

/// Only here as an internal tool for printing diagnostics across the ABI.
fn zregex_print(comptime fmt: []const u8, args: anytype) void {
    if (io_ref) |io| {
        io.print(fmt, args) catch {};
    } else {
        @panic("Null I/O reference cannot be accessed for printing. Please ensure library has been properly initialized!");
    }
}

fn c_file_to_str(file: *c_headers.FILE) ![]const u8 {
    var string_builder: std.ArrayList(u8) = try std.ArrayList(u8).initCapacity(allocator, 8);
    defer string_builder.deinit(allocator);
    while (c_headers.feof(file) == 0) {
        var buf: [1024]u8 = @splat(0);
        const read: usize = c_headers.fread(&buf, 1, 1023, file);
        try string_builder.appendSlice(allocator, buf[0..read]);
    }
    return string_builder.toOwnedSlice(allocator);
}

// Exported functions.
pub export fn zregex_init_zig(io_handle: *std.Io.Writer) callconv(.c) void { // Hooks into IO for zig files; C IO handle to be determined.
    io_ref = .{.zig = .{ .io = io_handle } };
}

pub export fn zregex_init_c(io_handle: *c_headers.FILE, callbackFn: *anyopaque) callconv(.c) void {
    io_ref = .{.c = .{ .out_file = io_handle, .callbackFn = @alignCast(@ptrCast(callbackFn)) } };
}

pub export fn zregex_init_python(callbackFn: *anyopaque) callconv(.c) void {
    io_ref = .{.python = .{.callbackFn = @alignCast(@ptrCast(callbackFn)) } };
}

pub export fn zregex_print_test() callconv(.c) void {
    if (io_ref) |io| {
        io.print("test\n", .{}) catch {};
    } else {
        @panic("Null I/O reference cannot be accessed for printing. Please ensure library has been properly initialized!");
    }
}

pub export fn zregex_print_bytecode(pattern_handle: PatternHandle) callconv(.c) void {
    const internal: *zregex.Pattern = @ptrCast(@alignCast(pattern_handle));
    if (io_ref) |io| {
        zregex.printBytecode(io, internal.*);
    } else {
        @panic("Null I/O reference cannot be accessed for printing. Please ensure library has been properly initialized!");
    }
}

pub export fn zregex_print_ast(pattern_handle: PatternHandle, options: zregex.ASTPrintOptions) callconv(.c) void {
    const internal: *zregex.Pattern = @ptrCast(@alignCast(pattern_handle));
    if (io_ref) |io| {
        zregex.printAST(io, internal.*, options);
    } else {
        @panic("Null I/O reference cannot be accessed for printing. Please ensure library has been properly initialized!");
    }
}

pub export fn zregex_print_test_match(match: ?*Match) callconv(.c) void {
    var io: ZigCIO = undefined;
    if (io_ref) |non_null_io| {
        io = non_null_io;
    } else {
        @panic("Null I/O reference cannot be accessed for printing. Please ensure library has been properly initialized!");
    }
    const match_str = match.?.nameIndex("test");
    if (match_str) |str| {
        io.print("Testing match name \"test\": \"{s}\"\n", .{str}) catch |err| {
            std.debug.print("Error encountered in zregex: {s}\n", .{@errorName(err)});
        };
    } else {
        io.print("Testing match name \"test\": <NULL>\n", .{}) catch |err| {
            std.debug.print("Error encountered in zregex: {s}\n", .{@errorName(err)});
        };
    }
    const internal: *zregex.Pattern = @ptrCast(@alignCast(match.?.pattern_ptr));
    const match_id_container = internal.nameToId("test");
    if (match_id_container) |id| {
        io.print("Testing id fetch from name \"test\": {d}\n", .{id}) catch |err| {
            std.debug.print("Error encountered in zregex: {s}\n", .{@errorName(err)});
        };
    } else {
        io.print("Testing id fetch from name \"test\": <NULL>\n", .{}) catch |err| {
            std.debug.print("Error encountered in zregex: {s}\n", .{@errorName(err)});
        };
    }
}

pub export fn zregex_print_match(match: ?*Match) callconv(.c) void {
    var io: ZigCIO = undefined;
    if (io_ref) |non_null_io| {
        io = non_null_io;
    } else {
        @panic("Null I/O reference cannot be accessed for printing. Please ensure library has been properly initialized!");
    }
    if (match) |_| {} else {
        io.print("<NULL>\n", .{})  catch |err| {
            std.debug.print("Error encountered in zregex: {s}\n", .{@errorName(err)});
        };
        return;
    }
    const internal: *zregex.Pattern = @ptrCast(@alignCast(match.?.pattern_ptr));
    for (match.?.groups, 0..match.?.group_count) |item, id| {
        io.print("Group {d}", .{id}) catch |err| {
            std.debug.print("Error encountered in zregex: {s}\n", .{@errorName(err)});
        };
        if (internal.idToName(id)) |name| {
            io.print(" <{s}>", .{name}) catch |err| {
                std.debug.print("Error encountered in zregex: {s}\n", .{@errorName(err)});
            };
        }
        io.print(": ", .{}) catch |err| {
            std.debug.print("Error encountered in zregex: {s}\n", .{@errorName(err)});
        };
        if (item) |non_null_item| {
            io.print("\"{s}\"\n", .{non_null_item}) catch |err| {
                std.debug.print("Error encountered in zregex: {s}\n", .{@errorName(err)});
            };
        } else {
            io.print("<NULL>\n", .{}) catch |err| {
                std.debug.print("Error encountered in zregex: {s}\n", .{@errorName(err)});
            };
        }
    }
}

pub export fn zregex_compile(str: [*:0]u8) callconv(.c) PatternHandle {
    const string: []u8 = std.mem.span(str);
    var pattern: zregex.Pattern = zregex.compile(allocator, string) catch {
        return null;
    };
    const ret = allocator.create(zregex.Pattern) catch {
        pattern.deinit();
        return null;
    };
    ret.* = pattern;
    return @ptrCast(ret);
}

pub export fn zregex_destroy_pattern(pattern_handle: PatternHandle) callconv(.c) void {
    const pat: *zregex.Pattern = @ptrCast(@alignCast(pattern_handle));
    pat.deinit();
    allocator.destroy(pat);
}

pub export fn zregex_match(pattern_handle: PatternHandle, string: [*:0]u8) callconv(.c) ?*Match {
    const pat: *zregex.Pattern = @ptrCast(@alignCast(pattern_handle));
    const str = std.mem.span(string);
    const match_item: ?zregex.Match = pat.match(allocator, str) catch {
        return null;
    };
    return to_c_match(match_item, pat);
}

pub export fn zregex_match_all(pattern_handle: PatternHandle, string: [*:0]u8) callconv(.c) ?*MultiMatch {
    const pat: *zregex.Pattern = @ptrCast(@alignCast(pattern_handle));
    const str = std.mem.span(string);
    const match_container: ?[]zregex.Match = pat.matchAll(allocator, str) catch {
        return null;
    };
    defer allocator.free(match_container.?);
    return to_c_multi_match(match_container, pat);
}

pub export fn zregex_match_file(pattern_handle: PatternHandle, file: *c_headers.FILE) callconv(.c) ?*Match {
    const pat: *zregex.Pattern = @ptrCast(@alignCast(pattern_handle));
    const str = c_file_to_str(file) catch {
        return null;
    };
    defer allocator.free(str);
    const match_item = pat.match(allocator, str) catch {
        return null;
    };
    return to_c_match(match_item, pat);
}

pub export fn zregex_match_all_file(pattern_handle: PatternHandle, file: *c_headers.FILE) callconv(.c) ?*MultiMatch {
    const pat: *zregex.Pattern = @ptrCast(@alignCast(pattern_handle));
    const str = c_file_to_str(file) catch {
        return null;
    };
    const match_container: ?[]zregex.Match = pat.matchAll(allocator, str) catch {
        return null;
    };
    defer allocator.free(match_container.?);
    return to_c_multi_match(match_container, pat);
}

pub export fn zregex_name_index(match_handle: *Match, name: [*:0]const u8) callconv(.c) ?[*:0]const u8 {
    const pat: *zregex.Pattern = @ptrCast(@alignCast(match_handle.pattern_ptr));
    const cap_id: ?usize = pat.nameToId(std.mem.span(name));
    if (cap_id) |id| {
        return match_handle.groups[id];
    } else {
        return null;
    }
}

pub export fn zregex_id_index(match_handle: *Match, id: usize) callconv(.c) ?[*:0]const u8 {
    if (id < match_handle.group_count) {
        return match_handle.groups[id];
    } else {
        return null;
    }
}

// Returns a C-style optional that contains the id corresponding to a specific name in a ZRegex pattern.
pub export fn zregex_name_to_id(pattern_handle: PatternHandle, name: [*:0]const u8) callconv(.c) CStyleOptional(usize) {
    const pat: *zregex.Pattern = @ptrCast(@alignCast(pattern_handle));
    const cap_id: ?usize = pat.nameToId(std.mem.span(name));
    if (cap_id) |id| {
        return .{ .value = id, .present = true };
    } else {
        return .{ .value = undefined, .present = false };
    }
}

// Allocates a new string representing the name corresponding with the id, if present. (names are stored internally as non-sentinel slices of the string they're compiled from)
pub export fn zregex_id_to_name(pattern_handle: PatternHandle, id: usize) callconv(.c) ?[*:0]const u8 {
    const pat: *zregex.Pattern = @ptrCast(@alignCast(pattern_handle));
    const name = pat.idToName(id);
    if (name) |non_null_name| {
        var allocation: [*:0]u8 = allocator.allocSentinel(u8, non_null_name.len, 0) catch { return null; };
        @memcpy(allocation[0..non_null_name.len], non_null_name[0..]);
        return allocation;
    } else {
        return null;
    }
}

pub export fn zregex_destroy_name(name: [*:0]const u8) callconv(.c) void {
    allocator.free(std.mem.span(name));
}

pub export fn zregex_destroy_match(match_handle: *Match) callconv(.c) void {
    for (0..match_handle.group_count) |i| {
        if (match_handle.groups[i]) |curgrp| {
            allocator.free(curgrp[0..std.mem.len(curgrp):0]);
        }
    }
    allocator.free(match_handle.groups[0..match_handle.group_count]);
    allocator.destroy(match_handle);
}

pub export fn zregex_destroy_multi_match(multi_match_handle: *MultiMatch) void {
    for (0..multi_match_handle.len) |i| {
        zregex_destroy_match(multi_match_handle.matches[i]);
    }
}