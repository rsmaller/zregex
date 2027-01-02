//! # AST Types
//! AST types organized into a single file; exported types are accessible via core_types.zig.
const std = @import("std");
const type_reflection = @import("type_reflection.zig");
const core_types = @import("core_types.zig");
const repetition_types = @import("repetition_types.zig");
const generic_data_structure_types = @import("generic_data_structure_types.zig");

/// Parent node to another node constructed by a quantifier.
pub const RepetitionNode = struct { 
    child: *ASTNode,
    reps: repetition_types.RepetitionRangeType,
    rep_type: repetition_types.RepeaterType,
    /// A deep traversal check of equality between nodes.
    pub fn equals(self: *const RepetitionNode, other: RepetitionNode) bool {
        if (!self.reps.equals(other.reps)) {
            return false;
        }
        if (self.rep_type != other.rep_type) {
            return false;
        }
        if (!self.child.equals(other.child)) {
            return false;
        }
        return true;
    }
};

/// AST component representing any grammatical component in parentheses except subroutines.
pub const GroupNode = struct {
    expr: *ASTNode,
    id: ?usize,
    name: ?[]const u8, // Not nested in GroupNode for simplicity.
    type: union(enum) { 
        capturing: union(enum) {
            generic,
        }, 
        non_capturing: union(enum) {
            generic: void,
            atomic: void,
            lookahead: void,
            lookbehind: usize,
        },
    },
    negated: bool,
    /// A deep traversal check of equality between nodes.
    pub fn equals(self: *const GroupNode, other: GroupNode) bool {
        if (std.meta.activeTag(self.type) != std.meta.activeTag(other.type)) {
            return false;
        }
        if (self.id != other.id) {
            return false;
        }
        if (!self.expr.equals(other.expr)) {
            return false;
        }
        if (self.negated != other.negated) {
            return false;
        }
        switch (self.type) {
            .capturing => |capt| {
                if (std.meta.activeTag(capt) != std.meta.activeTag(other.type.capturing)) {
                    return false;
                }
            },
            .non_capturing => |non_capt| {
                if (std.meta.activeTag(non_capt) != std.meta.activeTag(other.type.non_capturing)) {
                    return false;
                }
            },
        }
        return true;
    }
};

/// AST component representing any elemental component, one that does not contain smaller grammatical units.
pub const AtomNode = struct {
    atom: union(enum) {
        true_literal: u8,
        backref: union(enum) {
            name: []const u8,
            id: usize,
        },
        digit: void,
        word: void,
        word_boundary: void,
        whitespace: void,
        line_start_anchor: void,
        line_end_anchor: void,
        global_start_anchor: void,
        global_end_anchor: void,
        loose_global_end_anchor: void,
        any: void,
        range: struct { // For ranges within char classes. Cannot contain metacharacters.
            character_min: u8,
            character_max: u8,
        },
    },
    inverted: bool,
    /// A deep traversal check of equality between nodes.
    pub fn equals(self: *const AtomNode, other: AtomNode) bool {
        if (std.meta.activeTag(self.atom) != std.meta.activeTag(other.atom)) {
            return false;
        }
        switch (self.atom) {
            .true_literal => |chr| {
                if (chr != other.atom.true_literal) {
                    return false;
                }
            },
            .range => |range| {
                if (range.character_min != other.atom.range.character_min) {
                    return false;
                }
                if (range.character_max != other.atom.range.character_max) {
                    return false;
                }
            },
            .backref => |ref| {
                if (std.meta.activeTag(ref) != std.meta.activeTag(other.atom.backref)) {
                    return false;
                }
                switch (ref) {
                    .name => |name| {
                        if (!std.mem.eql(u8, name, other.atom.backref.name)) {
                            return false;
                        }
                    },
                    .id => |id| {
                        if (id != other.atom.backref.id) {
                            return false;
                        }
                    }
                }
            },
            else => {},
        }
        return self.inverted == other.inverted;
    }
};

/// AST compnent representing a set of alternation operations.
/// Same as concatenation but semantically different and in a higher order function.
pub const AlternationNode = struct {
    parts: []*ASTNode,
    /// A deep traversal check of equality between nodes.
    pub fn equals(self: *const AlternationNode, other: AlternationNode) bool {
        if (self.parts.len != other.parts.len) {
            return false;
        }
        for (self.parts, 0..) |_, i| {
            if (!self.parts[i].equals(other.parts[i])) {
                return false;
            }
        }
        return true;
    }
}; 

/// AST component representing a set of concatenated nodes.
pub const ConcatenationNode = struct {
    parts: []*ASTNode,
    /// A deep traversal check of equality between nodes.
    pub fn equals(self: *const ConcatenationNode, other: ConcatenationNode) bool {
        if (self.parts.len != other.parts.len) {
            return false;
        }
        for (self.parts, 0..) |_, i| {
            if (!self.parts[i].equals(other.parts[i])) {
                return false;
            }
        }
        return true;
    }
};

/// AST component representing a character class.
pub const ClassNode = struct {
    items: []AtomNode,
    negated: bool,
    /// A deep traversal check of equality between nodes.
    pub fn equals(self: *const ClassNode, other: ClassNode) bool {
        if (self.negated != other.negated) {
            return false;
        }
        if (self.items.len != other.items.len) {
            return false;
        }
        for (0..self.items.len) |i| {
            if (!self.items[i].equals(other.items[i])) {
                return false;
            }
        }
        return true;
    }
};

/// AST component representing a subroutine.
pub const SubroutineNode = struct {
    data: union(enum) {
        name: []const u8,
        id: usize,
    },
    /// Used during analysis; recursive subroutines can't have their match lengths functionally calculated.
    recursive: bool, 
    /// Returns the group ID represented by the subroutine, even if the subroutine is declared by group name.
    pub fn id(self: *const @This(), name_map: core_types.NameIDMap) !usize {
        return switch(self.data) {
            .id => |sw_id| sw_id,
            .name => |name| name_map.name_to_id_map.get(name) orelse return core_types.AnalysisError.NonExistentGroupName,
        };
    }
    /// A deep traversal check of equality between nodes.
    pub fn equals(self: *const @This(), other: @This()) bool {
        if (std.meta.activeTag(self.data) != std.meta.activeTag(other.data)) return false;
        switch(self.data) {
            .name => |name| {
                if (!std.mem.eql(u8, name, other.data.name)) {
                    return false;
                }
            },
            .id => |grp_id| {
                if (grp_id != other.data.id) {
                    return false;
                }
            },
        }
        return self.recursive == other.recursive;
    }
};

/// The main pre-analysis AST node type, a union of all the other possible AST 
/// types. Provides methods for duplicating and checking equality between nodes.
pub const ASTNode = union(enum) {
    atom: AtomNode,
    concatenation: ConcatenationNode,
    alternation: AlternationNode,
    group: GroupNode,
    repetition: RepetitionNode,
    class: ClassNode,
    subroutine: SubroutineNode,
    epsilon: void, // Generic empty node.
    failed_parse: void,
    /// Creates simple void-valued tag nodes in-place.
    pub fn create(allocator: std.mem.Allocator, comptime tag: std.meta.Tag(@This())) !*@This() {
        const ret = try allocator.create(@This());
        if (comptime @FieldType(@This(), @tagName(tag)) == void) { 
            ret.* = tag;
        } else {
            @compileError("Can't assign non-void tag to ASTNode without values. Please create a node with data!");
        }
        return ret;
    }
    /// Creates any AST node (with data) in-place.
    pub fn createWithData(allocator: std.mem.Allocator, data: ASTNode) !*@This() {
        const ret = try allocator.create(@This());
        ret.* = data;
        return ret;
    }
    /// Returns a 1-to-1 copy of an AST using a recursive deep copy.
    pub fn duplicate(self: *const ASTNode, allocator: std.mem.Allocator) !*@This() {
        const ret = try allocator.create(ASTNode);
        errdefer allocator.destroy(ret);
        ret.* = self.*; // Copy the entire node's data over and re-assign pointers after.
        switch (ret.*) {
            .subroutine => |*subrout| {
                switch (subrout.data) {
                    .name => |name| {
                        subrout.data.name = try allocator.dupe(u8, name); // duplicate subroutine name.
                    },
                    else => {}
                }
            },
            .atom => |*atom| { // Right now, only have to duplicate backref name. If changed, make sure deep copy respects that!
                switch (atom.atom) {
                    .backref => |*ref| {
                        switch (ref.*) {
                            .name => |*name| {
                                name.* = try allocator.dupe(u8, name.*); // duplicate backref name.
                            },
                            else => {}
                        }
                    },
                    else => {},
                }
            },
            .concatenation => |*concat| {
                const new_alloc = try allocator.alloc(*ASTNode, concat.parts.len);
                for (concat.parts, 0..) |item, i| {
                    new_alloc[i] = try item.duplicate(allocator); // Recursively duplicate every item in concat.
                } 
                concat.parts = new_alloc;
            },
            .alternation => |*alt| {
                const new_alloc = try allocator.alloc(*ASTNode, alt.parts.len);
                for (alt.parts, 0..) |item, i| {
                    new_alloc[i] = try item.duplicate(allocator);
                }
                alt.parts = new_alloc;
            },
            .group => |*grp| {
                if (grp.name) |name| {
                    grp.name = try allocator.dupe(u8, name);
                } else {
                    grp.name = null; // Shouldn't be necessary but just in case. 
                }
                grp.expr = try grp.expr.duplicate(allocator);
            },
            .repetition => |*rep| {
                rep.child = try rep.child.duplicate(allocator);
            },
            .class => |*cls| {
                cls.items = try allocator.dupe(AtomNode, cls.items);
            },
            .epsilon => {},
            .failed_parse => {},
        }
        return ret;
    }
    /// A deep traversal check of equality between nodes, switching between nodes of respective types.
    pub fn equals(self: *const ASTNode, other: *const ASTNode) bool { // ASTs should be stored as pointers; expects comparison between pointer types.
        if (std.meta.activeTag(self.*) != std.meta.activeTag(other.*)) {
            return false;
        }
        switch (self.*) {
            .subroutine => {
                if (!self.subroutine.equals(other.subroutine)) {
                    return false;
                }
            },
            .atom => {
                if (!self.atom.equals(other.atom)) {
                    return false;
                }
            },
            .alternation => |alt| {
                if (!alt.equals(other.alternation)) {
                    return false;
                }
            },
            .concatenation => |concat| {
                if (!concat.equals(other.concatenation)) {
                    return false;
                }
            },
            .group => |grp| {
                if (!grp.equals(other.group)) {
                    return false;
                }
            },
            .repetition => |rep| {
                if (!rep.equals(other.repetition)) {
                    return false;
                }
            },
            .class => |class_item| {
                if (!class_item.equals(other.class)) { // Compiler decided to complain about "access of union field 'class' while field 'class' is active".
                    return false;                      // Could be another bug? @ptrCast() fixes it, for now.
                }
            },
            .epsilon => {}, // Epsilons and failed parses contain no data and are always the same.
            .failed_parse => {},
        }
        return true;
    }
    /// Frees the AST in post-order traversal.
    pub fn deinit(self: *@This(), allocator: std.mem.Allocator) void {
        switch (self.*) {
            .atom => |atom| {
                switch(atom.atom) {
                    .backref => |ref| {
                        switch (ref) {
                            .name => |name| {
                                allocator.free(name);
                            },
                            else => {}
                        } 
                    },
                    else => {},
                }
                allocator.destroy(self);
            },
            .alternation => |alt| { // Comments are on calls to deinit for debugging convenience since the deinit function gets name-mangled.
                for (alt.parts) |item| {
                    item.deinit(allocator); // Alternation deinit.
                }
                allocator.free(alt.parts);
                allocator.destroy(self);
            },
            .concatenation => |concat| {
                for (concat.parts) |item| {
                    item.deinit(allocator); // Concatenation deinit.
                }
                allocator.free(concat.parts);
                allocator.destroy(self);
            },
            .group => |grp| {
                grp.expr.deinit(allocator); // Group child deinit.
                if (grp.name) |_| {
                    allocator.free(grp.name.?);
                }
                allocator.destroy(self);
            },
            .repetition => |rep| {
                rep.child.deinit(allocator); // Repetition child deinit.
                allocator.destroy(self);
            },
            .class => |class_item| {
                allocator.free(class_item.items);
                allocator.destroy(self);
            },
            .failed_parse => { // Failed parses point to a heap allocation and should be freed.
                allocator.destroy(self);
            },
            .epsilon => {
                allocator.destroy(self);
            }, 
            .subroutine => |subrout| {
                switch (subrout.data) {
                    .name => |name| {
                        allocator.free(name);
                    },
                    .id => {},
                }
                allocator.destroy(self);
            }
        }
    }
};

/// The user-facing AST type returned in a Pattern by the compiler, post-analysis.
pub const AnalyzedAST = struct { 
    /// The AST returned by the parser, decorated with post-analysis information.
    ast: *ASTNode,
    /// The number of groups the AST contains. Useful during code generation.
    group_count: usize,
    /// A stack (primarily used as an array) of AST nodes, where each node is a 
    /// group stored at the index of their ID.
    group_ast_stack: generic_data_structure_types.Stack(*ASTNode),
    /// An optional string literal contained within the pattern the analyzer found
    /// that can be searched for before entering the VM to do a match. In other words,
    /// this is for prefix-skip optimization.
    prefix: ?[]const u8,
    /// The group naming map later used for indexing match groups by name.
    /// The AnalyzedAST type does not own this map, therefore it does not free it.
    map: core_types.NameIDMap, 
    /// The allocator used for parsing, analysis, and code generation.
    allocator: std.mem.Allocator, 
    /// Deinitializes the contained AST, AST ID reference list, and prefix.
    /// For the sake of not bloating the namespace, and not exploding the size 
    /// of the AST, each node does not contain its own allocator.
    pub fn deinit(self: *@This()) void {
        self.ast.deinit(self.allocator); 
        self.group_ast_stack.deinit();
        if (self.prefix) |pref| {
            self.allocator.free(pref);
        }
    }
};
