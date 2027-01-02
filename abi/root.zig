//! # ZRegex ABI
//! The zregex dynamic lib module containing CABI-compatible functions which call 
//! the zregex main library functions. The functions in this file are all snake case 
//! to match C naming conventions, and the function names are identical to those in 
//! [zregex.h](https://github.com/rsmaller/zregex/blob/main/include/zregex.h).
//!
//! [Documentation Landing Page]() 
const std = @import("std");
const zregex = @import("zregex");
const c_headers = @import("c_headers");
const absorbError = zregex.type_reflection.absorbError;

/// The C-style callback function necessary for writing to an output interface.
/// Typically, this callback will be fwrite() or a wrapper for it.
pub const CIOWriterCallback = *const fn(*const anyopaque, usize, usize, *c_headers.FILE) callconv(.c) usize;

/// The Python-style callback function for writing to IO.
pub const PythonIOWriterCallback = *const fn([*]const u8, usize) callconv(.c) usize;

/// A union of various I/O callbacks for different platforms zregex supports.
/// This type abstracts away printing and internally handles the cross-ABI
/// printing dispatch.
const ABIAgnosticIO = union(enum) {
    /// Zig I/O structure.
    zig: struct { 
        /// Standard Zig writer interface.
        io: *std.Io.Writer,
    },
    /// C I/O structure.
    c: struct {
        /// C file pointer to be passed to file writer callback as output.
        out_file: *c_headers.FILE,
        /// C file writer callback.
        callbackFn: CIOWriterCallback,
    },
    /// Python I/O structure.
    python: struct {
        /// A custom python IO function which takes a string and string length to write to the IO.
        callbackFn: PythonIOWriterCallback, 
    },
    /// Conversion function to the ABIAgnosticIOWriter interface that allows this cross-ABI callback structure
    /// to be used as a *std.Io.Writer. This function handles the dispatching of different drain() methods 
    /// across ABI boundaries.
    pub fn toWriter(self: *const @This()) ABIAgnosticIOWriter {
        return ABIAgnosticIOWriter {
            .cross_platform_io = self.*,
            .writer = .{
                .buffer = &.{},
                .vtable = switch(self.*) {
                    .zig => &zig_vtable,
                    .c => &c_vtable,
                    .python => &python_vtable,
                },
            },
        };
    }
};

/// The std.Io.Writer vtable for Zig I/O, stored statically.
const zig_vtable = std.Io.Writer.VTable{ .drain = ABIAgnosticIOWriter.zigDrain };
/// The std.Io.Writer vtable for C I/O, stored statically.
const c_vtable = std.Io.Writer.VTable{ .drain = ABIAgnosticIOWriter.cDrain };
/// The std.Io.Writer vtable for Python I/O, stored statically.
const python_vtable = std.Io.Writer.VTable{ .drain = ABIAgnosticIOWriter.pythonDrain };

/// The owner structure that allows std.Io.Writer to be used cross-ABI with supported languages.
/// drain() methods can access the memory from this structure with @fieldParentPtr when the 
/// address of the writer field is passed in, allowing direct access to the I/O callback 
/// data.
const ABIAgnosticIOWriter = struct {
    /// An owned std.Io.Writer instance.
    writer: std.Io.Writer,
    /// Payload containing ABI callback data.
    cross_platform_io: ABIAgnosticIO,
    /// Zig-compatible implementation of draining I/O, without callbacks.
    pub fn zigDrain(w: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
        if (data.len == 0) return 0;
        const self: *@This() = @fieldParentPtr("writer", w);
        return self.cross_platform_io.zig.io.writeSplat(data, splat);
    }
    /// C-compatible implementation of draining I/O, with callbacks.
    pub fn cDrain(w: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
        if (data.len == 0) return 0;
        const self: *@This() = @fieldParentPtr("writer", w);
        const c_io = self.cross_platform_io.c;
        var result: usize = 0;
        for (data[0..data.len-1]) |item| {
            const written = c_io.callbackFn(@ptrCast(item.ptr), @sizeOf(u8), item.len, c_io.out_file);
            if (written != item.len) {
                return std.Io.Writer.Error.WriteFailed;
            }
            result += written;
        }
        for (0..splat) |_| {
            const item = data[data.len-1];
            const written = c_io.callbackFn(@ptrCast(item.ptr), @sizeOf(u8), item.len, c_io.out_file);
            if (written != item.len) {
                return std.Io.Writer.Error.WriteFailed;
            }
            result += written;
        }
        return result;
    }
    /// Python-compatible implementation of draining I/O, with callbacks.
    pub fn pythonDrain(w: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
        if (data.len == 0) return 0;
        const self: *@This() = @fieldParentPtr("writer", w);
        const py_io = self.cross_platform_io.python;
        var result: usize = 0;
        for (data[0..data.len-1]) |item| {
            const written = py_io.callbackFn(@ptrCast(item.ptr), item.len);
            if (written != item.len) {
                return std.Io.Writer.Error.WriteFailed;
            }
            result += written;
        }
        for (0..splat) |_| {
            const item = data[data.len-1];
            const written = py_io.callbackFn(@ptrCast(item.ptr), item.len);
            if (written != item.len) {
                return std.Io.Writer.Error.WriteFailed;
            }
            result += written;
        }
        return result;
    }
};

// -------------------- Per-Process Global State Values  --------------------

/// The Zig-exposed std.Io.Writer implementation.
var io_backend: ?ABIAgnosticIOWriter = null;
/// The std.Io.Writer implementation interface passed to I/O functions.
var writer: ?*std.Io.Writer = null;
/// Per-process allocator backend.
var gpa = std.heap.DebugAllocator(.{}){};
/// Per-process allocator.
const allocator = gpa.allocator();

// -------------------- C-Exported ZRegex Types  --------------------

/// Possibly null opaque pointer to a pattern; translates to a C void pointer in the corresponding header.
const PatternHandle = ?*opaque {};

/// Type factory for generating CABI-compatible optional types.
fn CStyleOptional(T: type) type {
    return extern struct {
        /// The original datatype passed in to the type factory.
        value: T,
        /// Boolean where false means this value is "null".
        present: bool,
    };
}

/// CABI-compatible reconstruction of zregex match struct with opaque pattern handle and char **groups.
pub const Match = extern struct { 
    /// An array of optional null-terminated strings representing the groups found by the VM, in order of ID.
    groups: [*]?[*:0]const u8,
    /// The number of groups in the match, and the length of the groups array.
    group_count: usize,
    /// A pointer to the pattern used to do matching, typed opaquely.
    pattern_ptr: PatternHandle,
    /// Clarifies the opaque pattern pointer to index into groups with a name. 
    /// Returns null if the name either references a null group or the name is not valid.
    pub fn nameIndex(self: *const @This(), name: []const u8) ?[*:0]const u8 {
        if (@as(*zregex.Pattern, @ptrCast(@alignCast(self.pattern_ptr))).nameToId(name)) |id| {
            return self.groups[id];
        }
        return null;
    }
    /// Indexes the group array directly with an ID. Returns null if the group 
    /// referenced by the ID is null or the ID is outside the bounds of the 
    /// groups array.
    pub fn idIndex(self: *const @This(), id: usize) ?[*:0]const u8 {
        if (id >= self.group_count) {
            return null;
        }
        return self.groups[id];
    }
};

/// A C-style slice of match pointers. Match pointers are used because matches
/// are individually allocated as they are created.
pub const MultiMatch = extern struct {
    /// Multi item pointer to match pointer; the .ptr of the slice.
    matches: [*]*Match,
    /// The length of the slice.
    len: usize,
};

// -------------------- Internal Functions  --------------------

/// Converts a Zig-style match item to a C-style one.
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

/// Converts a slice of Zig-style matches to a C-style multi-item match pointer.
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

/// Wrapper that allocates an entire file pointer's contents into a heap-allocated 
/// string buffer, much like readFileBuf() in the I/O wrapper module. 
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

// -------------------- Exported Functions  --------------------

/// Hook into Zig's std.Io.Writer interface.
pub export fn zregex_init_zig(io_handle: *std.Io.Writer) callconv(.c) void { // Hooks into IO for zig files; C IO handle to be determined.
    const tmp: ABIAgnosticIO = .{.zig = .{ .io = io_handle } };
    io_backend = tmp.toWriter();
    writer = &io_backend.?.writer;
}

/// Hook into C's IO with a file pointer and a file writer function.
pub export fn zregex_init_c(io_handle: *c_headers.FILE, callbackFn: CIOWriterCallback) callconv(.c) void {
    const tmp: ABIAgnosticIO = .{.c = .{ .out_file = io_handle, .callbackFn = @alignCast(@ptrCast(callbackFn)) } };
    io_backend = tmp.toWriter();
    writer = &io_backend.?.writer;
}

/// Hook into python's IO with a custom callback that takes a string and a length.
pub export fn zregex_init_python(callbackFn: PythonIOWriterCallback) callconv(.c) void {
    const tmp: ABIAgnosticIO = .{.python = .{.callbackFn = @alignCast(@ptrCast(callbackFn)) } };
    io_backend = tmp.toWriter();
    writer = &io_backend.?.writer;
}

/// Basic test to ensure the library could properly hook into IO.
pub export fn zregex_print_test() callconv(.c) void {
    if (writer) |io| {
        absorbError(io.print("test\n", .{}));
    } else {
        @panic("Null I/O reference cannot be accessed for printing. Please ensure library has been properly initialized!");
    }
}

/// Cross-ABI printing of bytecode.
pub export fn zregex_print_bytecode(pattern_handle: PatternHandle) callconv(.c) void {
    const internal: *zregex.Pattern = @ptrCast(@alignCast(pattern_handle));
    if (writer) |io| {
        zregex.printBytecode(io, internal.*);
    } else {
        @panic("Null I/O reference cannot be accessed for printing. Please ensure library has been properly initialized!");
    }
}

/// Cross-ABI printing of an AST.
pub export fn zregex_print_ast(pattern_handle: PatternHandle, options: zregex.ASTPrintOptions) callconv(.c) void {
    const internal: *zregex.Pattern = @ptrCast(@alignCast(pattern_handle));
    if (writer) |io| {
        zregex.printAST(io, internal.*, options);
    } else {
        @panic("Null I/O reference cannot be accessed for printing. Please ensure library has been properly initialized!");
    }
}

/// Cross-ABI test printing of an entire match.
pub export fn zregex_print_test_match(match: ?*Match) callconv(.c) void {
    var io: *std.Io.Writer = undefined;
    if (writer) |non_null_io| {
        io = non_null_io;
    } else {
        @panic("Null I/O reference cannot be accessed for printing. Please ensure library has been properly initialized!");
    }
    const match_str = match.?.nameIndex("test");
    if (match_str) |str| {
        absorbError(io.print("Testing match name \"test\": \"{s}\"\n", .{str}));
    } else {
        absorbError(io.print("Testing match name \"test\": <NULL>\n", .{}));
    }
    const internal: *zregex.Pattern = @ptrCast(@alignCast(match.?.pattern_ptr));
    const match_id_container = internal.nameToId("test");
    if (match_id_container) |id| {
        absorbError(io.print("Testing id fetch from name \"test\": {d}\n", .{id}));
    } else {
        absorbError(io.print("Testing id fetch from name \"test\": <NULL>\n", .{}));
    }
}

/// Cross-ABI printing of an entire match.
pub export fn zregex_print_match(match: ?*Match) callconv(.c) void {
    var io: *std.Io.Writer = undefined;
    if (writer) |non_null_io| {
        io = non_null_io;
    } else {
        @panic("Null I/O reference cannot be accessed for printing. Please ensure library has been properly initialized!");
    }
    if (match) |_| {} else {
        absorbError(io.print("<NULL>\n", .{}) );
        return;
    }
    const internal: *zregex.Pattern = @ptrCast(@alignCast(match.?.pattern_ptr));
    for (match.?.groups, 0..match.?.group_count) |item, id| {
        absorbError(io.print("Group {d}", .{id}));
        if (internal.idToName(id)) |name| {
            absorbError(io.print(" <{s}>", .{name}));
        }
        absorbError(io.print(": ", .{}));
        if (item) |non_null_item| {
            absorbError(io.print("\"{s}\"\n", .{non_null_item}));
        } else {
            absorbError(io.print("<NULL>\n", .{}));
        }
    }
}

/// Compile a pattern from a C-style string.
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

/// Free a pattern struct.
pub export fn zregex_destroy_pattern(pattern_handle: PatternHandle) callconv(.c) void {
    const pat: *zregex.Pattern = @ptrCast(@alignCast(pattern_handle));
    pat.deinit();
    allocator.destroy(pat);
}

/// Return one match against a pattern in a string.
pub export fn zregex_match(pattern_handle: PatternHandle, string: [*:0]u8) callconv(.c) ?*Match {
    const pat: *zregex.Pattern = @ptrCast(@alignCast(pattern_handle));
    const str = std.mem.span(string);
    const match_item: ?zregex.Match = pat.match(allocator, str) catch {
        return null;
    };
    return to_c_match(match_item, pat);
}

/// Return every possible non-overlapping match against a pattern in a string.
pub export fn zregex_match_all(pattern_handle: PatternHandle, string: [*:0]u8) callconv(.c) ?*MultiMatch {
    const pat: *zregex.Pattern = @ptrCast(@alignCast(pattern_handle));
    const str = std.mem.span(string);
    const match_container: ?[]zregex.Match = pat.matchAll(allocator, str) catch {
        return null;
    };
    defer allocator.free(match_container.?);
    return to_c_multi_match(match_container, pat);
}

/// Return one match against a pattern in a file.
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

/// Return every possible non-overlapping match against a pattern in a file.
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

/// Get a group from a match container using the group's name.
pub export fn zregex_name_index(match_handle: *Match, name: [*:0]const u8) callconv(.c) ?[*:0]const u8 {
    const pat: *zregex.Pattern = @ptrCast(@alignCast(match_handle.pattern_ptr));
    const cap_id: ?usize = pat.nameToId(std.mem.span(name));
    if (cap_id) |id| {
        return match_handle.groups[id];
    } else {
        return null;
    }
}

/// Get a group from a match container using the group's ID.
pub export fn zregex_id_index(match_handle: *Match, id: usize) callconv(.c) ?[*:0]const u8 {
    if (id < match_handle.group_count) {
        return match_handle.groups[id];
    } else {
        return null;
    }
}

/// Returns a C-style optional that contains the id corresponding to a specific name in a ZRegex pattern.
pub export fn zregex_name_to_id(pattern_handle: PatternHandle, name: [*:0]const u8) callconv(.c) CStyleOptional(usize) {
    const pat: *zregex.Pattern = @ptrCast(@alignCast(pattern_handle));
    const cap_id: ?usize = pat.nameToId(std.mem.span(name));
    if (cap_id) |id| {
        return .{ .value = id, .present = true };
    } else {
        return .{ .value = undefined, .present = false };
    }
}

/// Allocates a new string representing the name corresponding with the id, if present. 
/// Names are stored internally as non-sentinel slices of the string they're compiled from,
/// therefore a new allocation is necessary.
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

/// Free a string generated from zregex_id_to_name().
pub export fn zregex_destroy_name(name: [*:0]const u8) callconv(.c) void {
    allocator.free(std.mem.span(name));
}

/// Free a single match struct.
pub export fn zregex_destroy_match(match_handle: *Match) callconv(.c) void {
    for (0..match_handle.group_count) |i| {
        if (match_handle.groups[i]) |curgrp| {
            allocator.free(curgrp[0..std.mem.len(curgrp):0]);
        }
    }
    allocator.free(match_handle.groups[0..match_handle.group_count]);
    allocator.destroy(match_handle);
}

/// Free a slice of matches.
pub export fn zregex_destroy_multi_match(multi_match_handle: *MultiMatch) void {
    for (0..multi_match_handle.len) |i| {
        zregex_destroy_match(multi_match_handle.matches[i]);
    }
}

