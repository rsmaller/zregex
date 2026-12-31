//! # Type Reflection API
//! This module contains wrapper functions that use Zig's preexisting type reflection API.
//! Many of these functions are shorthands for various type-based dispatching tasks.
const std = @import("std");
const lang = std.lang;

// -------------------- Pointer and Optional Indirection Functions --------------------

/// Destroys error union data of a type and replaces the type with a filled 
/// optional value on success and null on an error. If the type of the 
/// payload is void, void is always returned.
pub fn unwrapErrorToOptional(item: anytype) UnwrappedError(@TypeOf(item)) {
    if (UnwrappedError(@TypeOf(item)) == void) {
        return void;
    }
    return item catch null;
}

/// Takes an expression that can error and prints out
/// an error encountered message instead of returning 
/// the error through the callstack. If an error occurs,
/// this function will return null. Otherwise, the 
/// original value wil be returned. This is used to 
/// permit errorable operations in places where errors
/// cannot happen, such as across an ABI.
pub fn absorbError(expr: anytype) UnwrappedError(@TypeOf(expr)) {
    const ret = expr catch |err| {
        std.debug.print("Error encountered in zregex: {s}\n", .{@errorName(err)});
        if (comptime UnwrappedError(@TypeOf(expr)) != void) {
            return null; 
        } else { 
            return; 
        }
    };
    if (comptime UnwrappedError(@TypeOf(expr)) != void) { // "return void;" is not permitted by the zig compiler.
        return ret;
    } else { 
        return; 
    }
}

/// Will peel back an optional value's optional if present.
pub fn unwrapOptional(item: anytype) UnwrappedOptional(@TypeOf(item)) {
    switch(@typeInfo(@TypeOf(item))) {
        .optional => {
            return item.?;
        },
        else => {
            return item;
        }
    }
}

/// Counts the number of pointer indirections a pointer type contains.
pub fn unwrappedPointerIndirectionCount(comptime T: type) comptime_int {
    switch(@typeInfo(T)) {
        .pointer => |ptr| {
            return unwrappedPointerIndirectionCount(ptr.child) + 1;
        },
        else => {
            return 0;
        }
    }
}

/// Gets the base value of a pointer value; dereferences all levels of pointer indirection from the pointed-to value.
pub fn unwrapPointer(item: anytype) UnwrappedPointer(@TypeOf(item)) {
    switch(@typeInfo(@TypeOf(item))) {
        .pointer => {
            return unwrapPointer(item.*);
        },
        else => {
            return item;
        }
    }
}

// -------------------- Pointer and Optional Indirection Type Factories --------------------

/// Returns a pointer type to T of "indirection" levels of indirection.
pub fn ChainedPointer(T: type, indirection: comptime_int) type {
    if (indirection <= 0) {
        return T;
    } 
    return ChainedPointer(*T, indirection - 1);
}

/// Returns a pointer type to T of "indirection" levels of const indirection.
pub fn ChainedConstPointer(T: type, indirection: comptime_int) type {
    if (indirection <= 0) {
        return T;
    }
    return ChainedConstPointer(*const T, indirection - 1);
}

/// Gets the base type of a pointer type; removes all levels of pointer indirection from the pointed-to type.
pub fn UnwrappedPointer(T: type) type {
    switch(@typeInfo(T)) {
        .pointer => |ptr| {
            return UnwrappedPointer(ptr.child);
        },
        else => {
            return T;
        }
    }
}


/// Will peel back an optional type's optional if present.
pub fn UnwrappedOptional(T: type) type {
    switch (@typeInfo(T)) {
        .optional => |opt| {
            return opt.child;
        },
        else => {
            return T;
        }
    }
}

/// Will peel back an error union type to an optional of its success payload type.
/// Turns regular types into optionals as well, only barring void.
pub fn UnwrappedError(T: type) type {
    switch (@typeInfo(T)) {
        .error_union => |err| {
            if (err.payload == void) { // Here so ?void is not returned;
                return void;           // the Zig compiler likes to complain about unused expression 
            }                          // values (of which there can't really be any for ?void) unless the type 
            return ?err.payload;       // of the expression is void.
        },
        else => {
            if (T == void) {
                return void;
            }
            return ?T;
        }
    }
}

// -------------------- Declaration- and Payload-Fetching Functions --------------------

/// Grabs a union's active tag and returns the payload for it.
pub fn activeUnionPayload(comptime item: anytype) @TypeOf(@field(item, @tagName(item))) {
    return @field(item, @tagName(item));
}

/// Grabs kind of a type by fetching the type info union's payload.
pub fn typeInfoPayload(T: type) @TypeOf(activeUnionPayload(@typeInfo(T))) {
    return activeUnionPayload(@typeInfo(T));
}

/// Takes in an array of types from std.builtin.Type and returns a boolean representing whether
/// a field has been made on an arbitrary type.
pub fn fieldExists(comptime T: type, comptime name: []const u8, comptime field_types: []const type) bool {
    if (!@hasField(T, name)) {
        return false;
    }
    const payload_type = TypeInfoPayloadType(@TypeOf(@field(T, name)));
    inline for (comptime field_types) |type_item| {
        if (comptime payload_type == type_item) {
            return true;
        }
    }
    return false;
}

/// Takes in an array of types from std.builtin.Type to assert a field has been made on an arbitrary type.
pub fn assertFieldExists(comptime T: type, comptime name: []const u8, comptime field_types: []const type) void {
    if (!@hasField(T, name)) {
        @compileError("Type " ++ @typeName(T) ++ " does not have field " ++ name ++ ". Please make sure the field exists and is marked pub");
    }
    const payload_type = TypeInfoPayloadType(@TypeOf(@field(T, name)));
    inline for (comptime field_types) |type_item| {
        if (comptime payload_type == type_item) {
            return;
        }
    }
    @compileError("Type " ++ @typeName(T) ++ " has field " ++ name ++ " but it is of type " ++ @typeName(payload_type) ++ " and not of the given types");
}

/// Takes in an array of types from std.builtin.Type and returns a boolean representing whether
/// a decl has been made on an arbitrary type.
pub fn declExists(comptime T: type, comptime name: []const u8, comptime decl_types: []const type) bool {
    if (!@hasDecl(T, name)) {
        return false;
    }
    const payload_type = TypeInfoPayloadType(@TypeOf(@field(T, name)));
    inline for (comptime decl_types) |type_item| {
        if (comptime payload_type == type_item) {
            return true;
        }
    }
    return false;
}

/// Takes in an array of types from std.builtin.Type to assert a decl has been made on an arbitrary type.
pub fn assertDeclExists(comptime T: type, comptime name: []const u8, comptime decl_types: []const type) void { // Takes in a type from std.builtin.Type to assert a decl of a specific builtin type exists.
    if (!@hasDecl(T, name)) {
        @compileError("Type " ++ @typeName(T) ++ " does not have decl " ++ name ++ ". Please make sure the decl exists and is marked pub");
    }
    const payload_type = TypeInfoPayloadType(@TypeOf(@field(T, name)));
    inline for (comptime decl_types) |type_item| {
        if (comptime payload_type == type_item) {
            return;
        }
    }
    @compileError("Type " ++ @typeName(T) ++ " has decl " ++ name ++ " but it is of type " ++ @typeName(payload_type) ++ " and not of the given types");
}

// -------------------- Declaration- and Payload-Fetching Type Factories --------------------

/// Grabs kind of a type by fetching the type of the type info union's payload.
pub fn TypeInfoPayloadType(T: type) type {
    return @TypeOf(typeInfoPayload(T));
}

// /// Creates a bogus function in-place based on a signature.
pub fn BogusFunction(comptime Signature: type) Signature {
    const func: Signature = undefined;
    return func;
    // switch (@typeInfo(Signature)) {
    //     .@"fn" => |func| {
    //         _ = func;
    //     },
    //     else => {
    //         @compileError("Expected function type, received " ++ @typeName(Signature));
    //     },
    // }
} 

// -------------------- Type Printing Functions --------------------
pub fn printType(out_interface: anytype, comptime T: type) !void {
    const start_stack: [0]type = comptime undefined;
    try printTypeRecursive(out_interface, T, &start_stack, 0);
    try out_interface.print("\n", .{});
}

pub fn containsType(comptime arr: []const type, comptime T: type) bool {
    inline for (arr) |item| {
        if (item == T) return true;
    }
    return false;
}

pub fn printTypeRecursive(out_interface: anytype, comptime T: type, comptime recursion_stack: []const type, comptime recursion_level: usize) !void {
    if (containsType(recursion_stack, T)) {
        try out_interface.print("{s} <recursive>", .{@typeName(T)});
        return;
    } 
    switch (@typeInfo(T)) {
        .type => {
            try out_interface.print("type", .{});
        }, 
        .bool => {
            try out_interface.print("bool", .{});
        },
        .void => {
            try out_interface.print("void", .{});
        },
        .noreturn => {
            try out_interface.print("noreturn", .{});
	},
        .int => {
            try out_interface.print("{s}", .{@typeName(T)});
        },
        .float => {
            try out_interface.print("{s}", .{@typeName(T)});
        },
        .pointer => |ptr| {
            switch (ptr.size) {
                .slice => {
                    try out_interface.print("[", .{});
                    if (ptr.sentinel_ptr) |_| {
                        try out_interface.print(":{any}", .{ptr.sentinel().?});
                    }
                    try out_interface.print("]", .{});
                },
                .many => {
                    try out_interface.print("[*", .{});
                    if (ptr.sentinel_ptr) |_| {
                        try out_interface.print(":{any}", .{ptr.sentinel().?});
                    }
                    try out_interface.print("]", .{});
                },
                .one => {
                    try out_interface.print("*", .{});
                },
                .c => {
                    try out_interface.print("*c ", .{});
                },
            }
            if (ptr.attrs.@"align") |alignment| {
                try out_interface.print("align({d}) ", .{alignment});
            }
            if (ptr.attrs.@"const") {
                try out_interface.print("const ", .{});
            }
            try printTypeRecursive(out_interface, ptr.child, recursion_stack, recursion_level);
        },
        .array => |arr| {
            try out_interface.print("[{d}", .{arr.len});
            if (arr.sentinel_ptr) |_| {
                try out_interface.print(":{any}", .{arr.sentinel().?});
            }
            try out_interface.print("]", .{});
            try printTypeRecursive(out_interface, arr.child, recursion_stack, recursion_level);
	},
        .@"struct" => |str| {
            if (comptime containsType(recursion_stack, T)) {
                return;
            }
            const new_recursion_stack: []const type = recursion_stack ++ [1]type{T};
            switch (str.layout) {
                .@"extern" => {
                    try out_interface.print("extern ", .{});
                }, 
                .@"auto" => {
                }, 
                .@"packed" => {
                    try out_interface.print("packed ", .{});
                }, 
            }
            try out_interface.print("struct {{\n", .{});
            inline for (str.field_names, str.field_types) |name, field_type| {
                for (0..recursion_level+1) |_| {
                    try out_interface.print("    ", .{});
                }
                if (comptime containsType(new_recursion_stack, field_type)) {
                    break;
                }
                try out_interface.print("{s}: ", .{name});
                try printTypeRecursive(out_interface, field_type, new_recursion_stack[0..new_recursion_stack.len], recursion_level + 1);
                try out_interface.print(",\n" ,.{});
            }
            for (0..recursion_level) |_| {
                try out_interface.print("    ", .{});
            }
            try out_interface.print("}}", .{});
	},
        .comptime_float => {
            try out_interface.print("{s}", .{@typeName(T)});
        },
        .comptime_int => {
            try out_interface.print("{s}", .{@typeName(T)});
        },
        .undefined => {
            try out_interface.print("undefined", .{});
	},
        .null => {
            try out_interface.print("null", .{});
	},
        .optional => |opt| {
            try out_interface.print("?", .{});
            try printTypeRecursive(out_interface, opt.child, recursion_stack, recursion_level);
	},
        .error_union => |errun| {
            try printTypeRecursive(out_interface, errun.error_set, recursion_stack, recursion_level);
            try out_interface.print("!", .{});
            try printTypeRecursive(out_interface, errun.payload, recursion_stack, recursion_level);
	},
        .error_set => |errset| {
            try out_interface.print("{any}", .{errset});
	},
        .@"enum" => |enu| {
            try out_interface.print("enum({s}) {{\n", .{@typeName(enu.tag_type)});
            inline for (enu.field_names) |name| {
                for (0..recursion_level + 1) |_| {
                    try out_interface.print("    ", .{});
                }
                try out_interface.print("{s},\n", .{name});
            }
            for (0..recursion_level) |_| {
                try out_interface.print("    ", .{});
            }
            try out_interface.print("}}", .{});
	},
        .@"union" => |uni| {
            const new_recursion_stack: []const type = recursion_stack ++ [1]type{T};
            switch (uni.layout) {
                .@"extern" => {
                    try out_interface.print("extern ", .{});
                }, 
                .@"auto" => {
                }, 
                .@"packed" => {
                    try out_interface.print("packed ", .{});
                }, 
            }
            try out_interface.print("union", .{});
            if (uni.tag_type) |_| {
                try out_interface.print("(enum)", .{});
            }
            try out_interface.print(" {{\n", .{});
            inline for (uni.field_names, uni.field_types) |name, field_type| {
                for (0..recursion_level+1) |_| {
                    try out_interface.print("    ", .{});
                }
                if (comptime containsType(new_recursion_stack, field_type)) {
                    break;
                }
                try out_interface.print("{s}: ", .{name});
                try printTypeRecursive(out_interface, field_type, new_recursion_stack[0..new_recursion_stack.len], recursion_level + 1);
                try out_interface.print(",\n" ,.{});
            }
            for (0..recursion_level) |_| {
                try out_interface.print("    ", .{});
            }
            try out_interface.print("}}", .{});
	},
        .@"fn" => |func| {
            try out_interface.print("{any}", .{func});
	},
        .@"opaque" => {
            try out_interface.print("opaque", .{});
	},
        .frame => {
            try out_interface.print("frame", .{});
	},
        .@"anyframe" => {
            try out_interface.print("anyframe", .{});
	},
        .vector => {
            try out_interface.print("vector", .{});
	},
        .enum_literal => {
            try out_interface.print("enum_literal", .{});
	},
        .spirv => {
            try out_interface.print("spriv", .{});
	},
    } 
}

