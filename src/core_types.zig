//! The core module which contains the primary user-facing types.
const std = @import("std");
const type_reflection = @import("type_reflection.zig");
const vm = @import("vm.zig");

// -------------------- Public Structure Types --------------------

pub const ast_types = @import("ast_types.zig");

pub const instruction_types = @import("instruction_types.zig");

pub const ASTPrintOptions = @import("printing.zig").ASTPrintOptions;

/// Type which contains allocated information matching group names to IDs and IDs to names.
pub const NameIDMap = struct {
    name_to_id_map: std.StringHashMap(usize),
    id_to_name_map: std.AutoHashMap(usize, []const u8),
    allocator: std.mem.Allocator,
    pub fn deinit(self: *@This()) void {
        destroyNameMap(self.allocator, &self.name_to_id_map);
        self.id_to_name_map.deinit();
    }
};

/// The post-analysis and post-codegen type the compiler returns.
pub const Pattern = struct {
    ast: ?ast_types.AnalyzedAST,
    map: NameIDMap,
    bytecode: []instruction_types.Instruction,
    allocator: std.mem.Allocator,
    /// Grabs the first unanchored match in a file.
    pub fn matchFile(self: *const Pattern, allocator: anytype, file_reader: *std.Io.File.Reader) !?Match {
        const file_size = try file_reader.getSize();
        const file_buf = try file_reader.interface.readAllocAll(allocator, file_size);
        defer allocator.free(file_buf);
        return try vm.match(allocator, self, file_buf);
    }
    /// Grabs the first unanchored match in a string.
    pub fn match(self: *const Pattern, allocator: anytype, string: []const u8) !?Match {
        return try vm.match(allocator, self, string);
    }
    /// Returns every non-overlapping match in a string, matched from left to right.
    pub fn matchAll(self: *const Pattern, allocator: anytype, string: []const u8) !?[]Match {
        return try vm.matchAll(allocator, self, string);
    }
    /// Returns every non-overlapping match in a file, matched from left to right.
    pub fn matchAllFile(self: *const Pattern, allocator: anytype, file_reader: *std.Io.File.Reader) !?[]Match {
        const file_size = try file_reader.getSize();
        const file_buf = try file_reader.interface.readAllocAll(allocator, file_size);
        defer allocator.free(file_buf);
        return try vm.matchAll(allocator, self, file_buf);
    }
    pub fn deinit(self: *@This()) void {
        if (self.ast) |*ast| {
            ast.deinit();
        }
        self.map.deinit(); // Pattern owns the map from this instance and is responsible for freeing it.
        for (self.bytecode) |instruction| {
            switch (instruction) {
                .auto_skip_str => |str| {
                    self.allocator.free(str);
                },
                else => {}
            }
        }
        self.allocator.free(self.bytecode);

    }
    pub fn nameToId(self: *const @This(), name: []const u8) ?usize {
        return self.map.name_to_id_map.get(name);
    }
    pub fn idToName(self: *const @This(), id: usize) ?[]const u8 {
        return self.map.id_to_name_map.get(id);
    }
};

/// A regular expression match container the VM returns.
pub const Match = struct {
    groups: []?[:0]const u8,
    pattern_ptr: *const Pattern,
    allocator: std.mem.Allocator,
    pub fn deinit(self: *@This()) void {
        for (self.groups) |grp| {
            if (grp) |non_null_grp| {
                self.allocator.free(non_null_grp);
            }
        }
        self.allocator.free(self.groups);
    }
    pub fn nameIndex(self: *const @This(), name: []const u8) ?[]const u8 {
        if (self.pattern_ptr.nameToId(name)) |id| {
            return self.groups[id];
        }
        return null;
    }
    pub fn idIndex(self: *const @This(), id: usize) ?[]const u8 {
        return self.groups[id];
    }
};

// -------------------- Public Error Types --------------------

pub const ParsingError = error {
    TokenNotFound,
    EndOfString,
    BeforeStartOfString,
    InvalidRange,
    InvalidGroupName,
    NonAsciiString,
};


pub const AnalysisError = error {
    UnknownLength,
    VariableLookbehindLength,
    InvalidRepetition,
    NullGroupID,
    InvalidGroupName,
    InvalidGroupID,
    DuplicateGroupName,
};

pub const CodegenError = error {
    BadAnalysis, // Reserved for when a state is reached which should not be possible from analysis; i.e. the analyzer malfunctioned somehow.
    InvalidClassChild,
    InvalidLiteral,
    UnexpectedBytecodeType,
    NullGroupID,
};

pub const MatchError = error {
    NoGroupAllocation,
    DuplicateGroupAllocation,
    BadStackFrameType,
    BadHeaderScan,
    EmptyStack,
    OutOfBoundsStack,
    NullStackFrame,
    InvalidStackFrameMemberAccess,
    MissingStartFrame,
    InvalidMatchIndexRange,
    NullReturnAddress,
    ExceededRecursionDepth,
};

pub const DebugError = error {
    PossibleInfiniteLoop,
};

// -------------------- Public Functions --------------------

/// Destroys a StringHashMap and assumes it owns the items it contains.
/// Therefore, it frees the string keys contained in the map as well as
/// the map itself.
pub fn destroyNameMap(allocator: anytype, map: *std.StringHashMap(usize)) void {
    var iter = map.iterator();
    while (true) {
        const item = iter.next();
        if (item) |to_free| {
            allocator.free(to_free.key_ptr.*);
        }
        else { break; }
    }
    map.deinit();
}

