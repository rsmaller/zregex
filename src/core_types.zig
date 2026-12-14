// The core file which contains the primary user-facing types, marked pub.
const std = @import("std");
const type_reflection = @import("type_reflection.zig");
const vm = @import("vm.zig");

// Imported types from sorted files.
const ast_types = @import("ast_types.zig");
const instruction_types = @import("instruction_types.zig");

pub const NameIDMap = struct {
    name_to_id_map: std.StringHashMap(usize),
    id_to_name_map: std.AutoHashMap(usize, []const u8),
    allocator: std.mem.Allocator,
    pub fn deinit(self: *@This()) void {
        var iterator = self.id_to_name_map.iterator(); // Both maps use the same name heap allocations; only free names from one of them.
        while (iterator.next()) |entry| {
            self.allocator.free(entry.value_ptr.*); // Hashmap entries are pointers to the data, so type is *[]const u8, not []const u8.
        }
        self.name_to_id_map.deinit();
        self.id_to_name_map.deinit();
    }
};

pub const ASTPrintOptions = extern struct {
    show_match_width: bool = false,
};

pub const Pattern = struct {
    ast: ?ast_types.AnalyzedAST,
    map: NameIDMap,
    bytecode: []instruction_types.Instruction,
    allocator: std.mem.Allocator,
    pub fn matchFile(self: *const Pattern, allocator: anytype, file_reader: *std.Io.File.Reader) !?Match {
        const file_buf = try file_reader.interface.readAllocAll(allocator, try file_reader.getSize());
        defer allocator.free(file_buf);
        return try vm.match(allocator, self, file_buf);
    }
    pub fn match(self: *const Pattern, allocator: anytype, string: []const u8) !?Match {
        return try vm.match(allocator, self, string);
    }
    pub fn deinit(self: *@This()) void {
        if (self.ast) |*ast| {
            ast.deinit();
        }
        self.allocator.free(self.bytecode);
        self.map.deinit();
    }
    pub fn nameToId(self: *const @This(), name: []const u8) ?usize {
        return self.map.name_to_id_map.get(name);
    }
    pub fn idToName(self: *const @This(), id: usize) ?[]const u8 {
        return self.map.id_to_name_map.get(id);
    }
};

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

pub const ParsingError = error {
    TokenNotFound,
    EndOfString,
    BeforeStartOfString,
    InvalidRange,
    VariableLookbehindRange,
    InvalidGroupName,
    NonAsciiString,
};


pub const AnalysisError = error {
    UnknownLength,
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
