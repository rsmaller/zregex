//! The primary module for zregex; primarily exposes the compilation method, 
//! compiled pattern type with matching methods, and the match container type. 
const std = @import("std");
const analyzer = @import("analyzer.zig");
const parser = @import("parser.zig");
const codegen = @import("codegen.zig");
const printing = @import("printing.zig");

// -------------------- Public Types --------------------

// Type reflection wrapper API provided to the end user for declaration checks; they are useful!
pub const type_reflection = @import("type_reflection.zig"); 

// The main type interface to be exposed to the user.
pub const core_types = @import("core_types.zig"); 
                                                  
pub const custom_file_io = @import("custom_file_io.zig");

// Types that are re-namespaced to the root of the module to increase brevity of the type when used.
/// A fully compiled pattern with name mappings, the AST, and the bytecode.
pub const Pattern = core_types.Pattern; 
/// A match container with methods for name and ID indexing.
pub const Match = core_types.Match;
/// Printing options specifically for the printAST() function.
pub const ASTPrintOptions = core_types.ASTPrintOptions;

// -------------------- Public Functions --------------------

/// Prints the contents of a compiled pattern's AST to the given output interface.
pub fn printAST(out_interface: anytype, pattern: Pattern, options: ASTPrintOptions) void {
    printing.printAST(out_interface, pattern, options);
}

/// Prints the contents of a compiled pattern's name mappings to the given output interface.
pub fn printNameMap(out_interface: anytype, pattern: Pattern) void {
    printing.printNameMap(out_interface, pattern);
}

/// Prints the contents of a compiled pattern's bytecode to the given output interface.
pub fn printBytecode(out_interface: anytype, pattern: Pattern) void {
    printing.printBytecode(out_interface, pattern);
}

/// Prints the entire contents of a match container.
pub fn printMatch(out_interface: anytype, match: ?Match) void {
    printing.printMatch(out_interface, match);
}

/// Prints out a basic name map test for a match object. 
pub fn printTestMatch(out_interface: anytype, match: ?Match) void {
    printing.printTestMatch(out_interface, match);
}

/// Shorthand function for deinitializing a set of matches in a slice 
/// as well as the slice's own memory.
pub fn deinitMatches(allocator: anytype, matches: []Match) void {
    for (matches) |*match| {
        match.deinit();
    }
    allocator.free(matches);
}

/// Compiles a regular expression pattern string into a pattern container,
/// which has information about the resulting AST, name map, 
/// and the bytecode for doing matching.
pub fn compile(allocator: anytype, str_to_parse: []const u8) !Pattern {
    var ast = try parser.parse(allocator, str_to_parse);
    var analyzed_ast = analyzer.analyze(allocator, ast) catch |err| { // Only deinit the ast directly if analysis fails.
        ast.deinit(allocator);
        return err;
    };
    errdefer analyzed_ast.deinit(); // If errors occur elsewhere, deinit the entire analyzed ast including ast.
    const bytecode = try codegen.emit(allocator, analyzed_ast);
    // No need to defer at end; failure means it was never allocated.
    return Pattern{
        .ast = analyzed_ast,
        .map = analyzed_ast.map,
        .bytecode = bytecode,
        .allocator = allocator, // The compile function, analyzer, and codegen are all done under one allocator which is stored here.
    };
}


