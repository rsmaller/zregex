//! # Core Types
//! The main type interface to be exposed to the user.
const std = @import("std");
const type_reflection = @import("type_reflection.zig");
const vm = @import("vm.zig");

// -------------------- Public Structure Types --------------------

pub const ast_types = @import("ast_types.zig");

pub const instruction_types = @import("instruction_types.zig");

pub const ASTPrintOptions = @import("printing.zig").ASTPrintOptions;

/// Type which contains allocated information matching group names to IDs and IDs to names.
pub const NameIDMap = struct {
    /// A map for looking up a group ID based on the group's name.
    name_to_id_map: std.StringHashMap(usize),
    /// A map for looking up a group name based on the group's ID.
    id_to_name_map: std.AutoHashMap(usize, []const u8),
    /// The allocator used for parsing, analysis, and code generation.
    allocator: std.mem.Allocator,
    pub fn deinit(self: *@This()) void {
        destroyNameMap(self.allocator, &self.name_to_id_map);
        self.id_to_name_map.deinit();
    }
};

/// The post-analysis and post-codegen type the compiler returns.
pub const Pattern = struct {
    /// AST created by the parser with a name map and other post-analysis information.
    ast: ?ast_types.AnalyzedAST,
    /// The group name mapping; the Pattern type owns this map and is responsible for freeing it.
    map: NameIDMap,
    /// The data generated during code generation for the VM to use.
    bytecode: []instruction_types.Instruction,
    /// The allocator used for parsing, analysis, and code generation.
    allocator: std.mem.Allocator,
    /// Grabs the first unanchored match in a file.
    pub fn matchFile(self: *const Pattern, allocator: std.mem.Allocator, file_reader: *std.Io.File.Reader) !?Match {
        const file_size = try file_reader.getSize();
        const file_buf = try file_reader.interface.readAllocAll(allocator, file_size);
        defer allocator.free(file_buf);
        return try vm.match(allocator, self, file_buf);
    }
    /// Grabs the first unanchored match in a string.
    pub fn match(self: *const Pattern, allocator: std.mem.Allocator, string: []const u8) !?Match {
        return try vm.match(allocator, self, string);
    }
    /// Returns every non-overlapping match in a string, matched from left to right.
    pub fn matchAll(self: *const Pattern, allocator: std.mem.Allocator, string: []const u8) !?[]Match {
        return try vm.matchAll(allocator, self, string);
    }
    /// Returns every non-overlapping match in a file, matched from left to right.
    pub fn matchAllFile(self: *const Pattern, allocator: std.mem.Allocator, file_reader: *std.Io.File.Reader) !?[]Match {
        const file_size = try file_reader.getSize();
        const file_buf = try file_reader.interface.readAllocAll(allocator, file_size);
        defer allocator.free(file_buf);
        return try vm.matchAll(allocator, self, file_buf);
    }
    /// Frees the underlying data structures composing the pattern object.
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
    /// Consults the name map to return an ID corresponding to a group name.
    pub fn nameToId(self: *const @This(), name: []const u8) ?usize {
        return self.map.name_to_id_map.get(name);
    }
    /// Consults the name map to return an name corresponding to a group ID.
    pub fn idToName(self: *const @This(), id: usize) ?[]const u8 {
        return self.map.id_to_name_map.get(id);
    }
};

/// A container representing a successful VM match.
pub const Match = struct {
    /// An array of optional strings representing the groups found by the VM, in order of ID.
    groups: []?[:0]const u8,
    /// A pointer to the pattern used to do matching.
    pattern_ptr: *const Pattern,
    /// The allocator used for VM matching.
    allocator: std.mem.Allocator,
    /// Frees the data the match struct owns, primarily the slice of strings representing the 
    /// match groups.
    pub fn deinit(self: *@This()) void {
        for (self.groups) |grp| {
            if (grp) |non_null_grp| {
                self.allocator.free(non_null_grp);
            }
        }
        self.allocator.free(self.groups);
    }
    /// Index a group within a match based on the group's name.
    pub fn nameIndex(self: *const @This(), name: []const u8) ?[]const u8 {
        if (self.pattern_ptr.nameToId(name)) |id| {
            return self.groups[id];
        }
        return null;
    }
    /// Index a group within a match based on the group's ID.
    pub fn idIndex(self: *const @This(), id: usize) ?[]const u8 {
        return self.groups[id];
    }
};

// -------------------- Public Error Types --------------------

/// Errors encountered during the parsing of a pattern.
pub const ParsingError = error {
    /// General parsing error that signifies a token was expected but not encountered.
    /// This usually means the entered pattern was grammatically incorrect.
    TokenNotFound,
    /// General parsing error that signifies a token was expected but the entire input
    /// string was consumed. This usually means the entered pattern was grammatically 
    /// incorrect.
    EndOfString,
    /// Kept as a safeguard; if the scanner is told to roll back when no characters 
    /// were consumed and enters an invalid state with a functionally negative 
    /// string index, this error is thrown.
    BeforeStartOfString,
    /// Error that is thrown when a character class range is parsed but not permitted.
    InvalidRange,
    /// Error that is thrown when a group name is partially or fully parsed but not permitted.
    InvalidGroupName,
    /// Error that is thrown before parsing starts when the input string is not strictly ASCII.
    NonAsciiString,
};

/// Errors encountered during the analysis of a pattern.
pub const AnalysisError = error {
    /// An error simply representing the analyzer could not compute an AST node's matching range,
    /// either because the AST node contains infinite repetition, recursion, or other logic
    /// which prevents static analysis of its matching range. This is an error simply so the 
    /// value can propagate such that the parent node(s) also produce the same error and are 
    /// caught.
    UnknownLength,
    /// Error thrown when the analyzer cannot prove a lookbehind is of fixed length;
    /// ZRegex does not support variable length lookbehinds.
    VariableLookbehindLength,
    /// Error thrown when a node which does not permit repetition is quantified.
    InvalidRepetition,
    /// Error thrown when the analyzer expects a group to have an ID, such as when referenced
    /// by name or some other construction, but fails to find one.
    NullGroupID,
    /// Error thrown when the analyzer encounters an AST node which references a group name that
    /// was never declared or otherwise does not exist.
    NonExistentGroupName,
    /// Error thrown when the analyzer encounters an AST node which references a group ID that
    /// was never declared or otherwise does not exist.
    NonExistentGroupID,
    /// Error thrown when the analyzer sees two or more declarations of the same group name.
    DuplicateGroupName,
};

/// Errors encountered during code generation of an AST.
pub const CodegenError = error {
    /// Error thrown when a state is reached which should be unreachable. This would happen 
    /// if analysis failed to catch a semantic error; i.e. the analyzer malfunctioned somehow.
    UnreachableBranch, 
};

/// Errors encountered when the VM ends up in an invalid state.
pub const MatchError = error {
    /// Error thrown when trying to initialize the VM context but the allocation for group storage is not present.
    NoGroupAllocation,
    /// Error thrown when a group allocation instruction is read from the bytecode header but there is already an 
    /// allocation present.
    DuplicateGroupAllocation,
    /// Error thrown when the VM expects a stack frame with a given tag but finds another.
    BadStackFrameType,
    /// Error thrown when the bytecode header is not in the expected format.
    BadHeaderScan,
    /// Error thrown when a stack data structure is expected to contain data but does not.
    EmptyStack,
    /// Error thrown when a stack is indexed but the index is not within the bounds of the stack.
    OutOfBoundsStack,
    /// Error thrown when a referenced stack frame is expected to exist in a given configuration, 
    /// but the function fetching that frame could not find it.
    InvalidStackFrameMemberAccess,
    /// Error thrown when the VM tried to match a consuming character but doing so went past the end of 
    /// the string.
    EndOfString,
    /// Error thrown when a subroutine tries to return but encounters a null address.
    NullReturnAddress,
    /// Error thrown when the VM recurses beyond the depth configured in the build options.
    ExceededRecursionDepth,
};

/// Other errors present for testing purposes.
pub const DebugError = error {
    /// Error thrown when the instruction limit configured in the build options is reached.
    PossibleInfiniteLoop,
};

// -------------------- Public Functions --------------------

/// Destroys a StringHashMap and assumes it owns the items it contains.
/// Therefore, it frees the string keys contained in the map as well as
/// the map itself.
pub fn destroyNameMap(allocator: std.mem.Allocator, map: *std.StringHashMap(usize)) void {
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

