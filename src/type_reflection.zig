const std = @import("std");
const lang = std.lang;

// -------------------- Pointer and Optional Indirection Functions --------------------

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
/// the error through the callstack. This is used to 
/// permit errorable operations in places where errors
/// cannot happen, such as across an ABI.
pub fn absorbError(expr: anytype) UnwrappedError(@TypeOf(expr)) {
    const ret = expr catch |err| {
        std.debug.print("Error encountered in zregex: {s}\n", .{@errorName(err)});
        if (comptime UnwrappedError(@TypeOf(expr)) != void) { return null; }
        else { return; }
    };
    if (comptime UnwrappedError(@TypeOf(expr)) != void) { return ret; }
    else { return; }
}

// -------------------- Tag-Fetching Functions --------------------

/// Returns a tag-interfacing type for any given type that has tags.
pub fn Tag(comptime T: type) type {
    if(!@hasField(IntrospectedTypeInfoPayloadType(T), "tag_type")) {
        @compileError("Tagging can only be done for types that implement tag_type, type " ++ @typeName(T) ++ " is not a permitted type.");
    }
    switch(@typeInfo(T)) {
        .@"enum" => {
            return T;
        },
        .@"union" => |uni| {
            return unwrapOptional(uni.tag_type);
        },
        else => {
            return void;
        },
    }
}

// -------------------- Declaration- and Payload-Fetching Functions --------------------

/// Grabs a union's active tag and returns the payload for it.
pub fn ActiveUnionPayload(comptime item: anytype) @TypeOf(@field(item, @tagName(item))) {
    return @field(item, @tagName(item));
}

/// Grabs kind of a type by fetching the type info union's payload.
pub fn IntrospectedTypeInfoPayload(T: type) @TypeOf(ActiveUnionPayload(@typeInfo(T))) {
    return ActiveUnionPayload(@typeInfo(T));
}

/// Grabs kind of a type by fetching the type of the type info union's payload.
pub fn IntrospectedTypeInfoPayloadType(T: type) type {
    return @TypeOf(IntrospectedTypeInfoPayload(T));
}

/// Takes in an array of types from std.builtin.Type and returns a boolean representing whether
/// a field has been made on an arbitrary type.
pub fn fieldExists(comptime T: type, comptime name: []const u8, comptime field_types: []const type) bool {
    if (!@hasField(T, name)) {
        return false;
    }
    const payload_type = IntrospectedTypeInfoPayloadType(@TypeOf(@field(T, name)));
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
    const payload_type = IntrospectedTypeInfoPayloadType(@TypeOf(@field(T, name)));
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
    const payload_type = IntrospectedTypeInfoPayloadType(@TypeOf(@field(T, name)));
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
    const payload_type = IntrospectedTypeInfoPayloadType(@TypeOf(@field(T, name)));
    inline for (comptime decl_types) |type_item| {
        if (comptime payload_type == type_item) {
            return;
        }
    }
    @compileError("Type " ++ @typeName(T) ++ " has decl " ++ name ++ " but it is of type " ++ @typeName(payload_type) ++ " and not of the given types");
}

// -------------------- General Type-Generic Functions --------------------

/// Compares two items with variable pointer indirections of types that are either trivially
/// comparable or comparable with an equals() method.
pub fn genericEqualityDispatch(a: anytype, b: anytype) bool {
    const item1 = unwrapPointer(a); // Compare dereferenced values of pointer elements; does not perform address comparison.
    const item2 = unwrapPointer(b);
    const T = @TypeOf(item1);
    if (T != @TypeOf(item2)) { // Check type equality; error when comparing different types.
        @compileError("Cannot compare different types " ++ @typeName(T) ++ " and " ++ @typeName(@TypeOf(item2)));
    }
    switch (comptime @typeInfo(T)) {
        .int, .float, .bool, .comptime_int, .comptime_float, .@"enum", .error_set => {
            return item1 == item2;
        },
        .@"struct", .@"union" => {
            assertDeclExists(T, "equals", (&[_]type{std.builtin.Type.Fn})[0..]); // When comparing structs and unions, ensure both have the equals method and agree on equality.
            return item1.equals(item2) and item2.equals(item1);
        },
        else => {
            @compileError("Types " ++ @TypeOf(a) ++ " and " ++ @TypeOf(b) ++ " are not comparable");
        }
    }
}

/// Trivial type checking assertion.
pub fn assertTypeEquality(comptime a: type, comptime b: type) void {
    if (a == b) return;
    @compileError("Expected type " ++ @typeName(a) ++ " but found " ++ @typeName(b));
}

// -------------------- Experimental: Extern Struct Factory Functions --------------------

/// Inspects a type and returns true if it must be transformed to be used as an extern type.
/// Returns false if the type is extern-able as is, and returns null if the type does not 
/// have a meaningful extern representation.
pub fn needsExternConversion(comptime T: type) ?bool {
    const t_type_info = @typeInfo(T);
    switch (t_type_info) {
        .@"struct" => |info| {
            if (info.layout == .@"packed") {
                return null;
            }
            return info.layout != .@"extern";
        },
        .@"enum" => {
            return true;
        },
        .@"union" => |info| {
            if (info.layout == .@"packed") {
                return null;
            }
            return info.layout != .@"extern" and info.tag_type != null;
        },
        .pointer => |info| {
            return info.size == .slice;
        },
        .bool, .comptime_float, .comptime_int, .int, .float, .enum_literal, .void => {
            return false;
        }, 
        .optional => |opt| {
            if (@typeInfo(opt.child) == .pointer and @typeInfo(opt.child).pointer.size != .slice) {
                return false;
            }
            return true;
        },
        else => {
            return null;
        }
    }
}

/// Converts a structure type into an extern-compatible representation.
/// This is only meant for converting a structure type into a known-memory
/// representation, and it therefore does no conversion across pointer indirection.
/// Pointer slices will be restructured, but the child type of the pointer will not
/// be touched.
pub fn ExternedStruct(comptime T: type) type { comptime {
    const t_type_info = @typeInfo(T);
    if (!(needsExternConversion(T) orelse @compileError("Type " ++ @typeName(T) ++ " has no meaningful extern representation"))) return T;
    switch (t_type_info) {
        .@"struct" => |str| {
            var field_type_list: [str.field_types.len]type = undefined;
            for (str.field_types, 0..) |field_type, i| {
                field_type_list[i] = ExternedStruct(field_type);
            }
            return @Struct(
                .@"extern", str.backing_integer, str.field_names, &field_type_list, str.field_attrs
            );
        },
        .@"union" => |uni| {
            if (uni.tag_type) |_| {
                var union_field_type_list: [uni.field_types.len]type = undefined;
                for (uni.field_types, 0..) |field_type, i| {
                    union_field_type_list[i] = ExternedStruct(field_type);
                }
                const union_type = @Union(
                    .@"extern", null, uni.field_names, &union_field_type_list, uni.field_attrs
                );
                var num_arr: [uni.field_names.len]u64 = @splat(0);
                for (0..uni.field_names.len) |i| {
                    num_arr[i] = i;    
                }
                const enum_type = @Enum(u64, .nonexhaustive, uni.field_names, &num_arr);
                const field_type_list: [2]type = .{enum_type, union_type};
                const field_name_list: [2][:0]const u8 = .{"tag", "union_data"};
                const field_attr_list: [2]lang.Type.Struct.FieldAttributes = .{ .{ .@"align" = null }, .{ .@"align" = null } };
                return @Struct(
                    .@"extern", null, &field_name_list, &field_type_list, &field_attr_list
                );
            } else {
                var field_type_list: [uni.field_types.len]type = undefined;
                for (uni.field_types, 0..) |field_type, i| {
                    field_type_list[i] = ExternedStruct(field_type);
                }
                return @Union(
                    .@"extern", null, uni.field_names, &field_type_list, uni.field_attrs
                );
            }
        },
        .pointer => |ptr| { // Pointer area only reached if ptr is a slice.
            var field_type_list: [2]type = .{@Pointer(.many, ptr.attrs, ptr.child, ptr.sentinel()), usize};
            const field_name_list: [2][:0] const u8 = .{"ptr", "len"};
            const field_attr_list: [2]lang.Type.Struct.FieldAttributes = .{ .{ .@"align" = null }, .{ .@"align" = null } };
            return @Struct(
                .@"extern", null, &field_name_list, &field_type_list, &field_attr_list
            );
        },
        .optional => |opt| { // This is only reached if the child is a slice ptr or non ptr.
            var field_type_list: [2]type = .{ExternedStruct(opt.child), bool};
            const field_name_list: [2][:0] const u8 = .{"data", "present"};
            const field_attr_list: [2]lang.Type.Struct.FieldAttributes = .{ .{ .@"align" = null }, .{ .@"align" = null } };
            return @Struct(
                .@"extern", null, &field_name_list, &field_type_list, &field_attr_list
            );
        },
        .@"enum" => |enu| {
            var new_enum_vals: [enu.field_values.len]u64 = undefined;
            for (0..enu.field_values.len) |i| {
                new_enum_vals[i] = @intCast(enu.field_values[i]);
            }
            return @Enum(u64, enu.mode, enu.field_names, &new_enum_vals);
        },
        .bool, .comptime_float, .comptime_int, .int, .float, .enum_literal, .void => {
            return T;
        }, 
        else => {
            @compileError("Type " ++ @typeName(T) ++ " cannot be converted to an extern representation");
        },
    }}
}

pub fn toExternData(data: anytype) ExternedStruct(@TypeOf(data)) {
     var result: ExternedStruct(@TypeOf(data)) = undefined;
     switch (comptime @typeInfo(@TypeOf(data))) {
        .@"struct" => |str| {
            inline for (str.field_names) |name| {
                if (comptime !@hasField(@TypeOf(result), name)) {
                    @compileError("Type " ++ @typeName(@TypeOf(data)) ++ " does not have field " ++ name);
                }
                @field(result, name) = toExternData(@field(data,name));
            }
        },
        .@"union" => {
            switch (data) { 
                inline else => |payload, tag| {
                    @field(result.union_data, @tagName(tag)) = toExternData(payload);
                }
            }
            result.tag = @enumFromInt(@as(u64, @intFromEnum(std.meta.activeTag(data))));
        },
        .pointer => |ptr| {
            switch(ptr.size) {
                .slice => {
                    // result.ptr = data.ptr; // This operation is unsafe and causes the compiler to become very confused, and it will
                                              // continue to do so until a runtime-ifier operation is implemented.
                    result.len = data.len;
                }, 
                else => {
                    result = data;
                },
            } 
        },
        .optional => |opt| {
            switch(@typeInfo(opt.child)) {
                .pointer => |ptr| {
                    switch (ptr.size) {
                        .slice => {
                            result.present = data != null;
                            if (data) |non_null_data| {
                                result.data = toExternData(non_null_data);
                            } else {
                                result.data = undefined;
                            }
                        },
                        else => {
                            result = data;
                        }
                    }
                },
                else => {
                    result.present = data != null;
                    result.data = data orelse undefined;
                }
            }
        },
        .@"enum" => {
            result = @intFromEnum(data);
        },
        .bool, .comptime_float, .comptime_int, .int, .float, .enum_literal, .void => {
            result = data;
        }, 
        inline else => {
            unreachable;
        }
     }
     return result;
}


// -------------------- Type Printing Functions --------------------
pub fn printType(out_interface: anytype, comptime T: type) !void {
    const start_stack: [0]type = comptime undefined;
    try printTypeRecursive(out_interface, T, &start_stack, 0);
    try out_interface.print("\n", .{});
}

fn containsType(comptime arr: []const type, comptime T: type) bool {
    inline for (arr) |item| {
        if (item == T) return true;
    }
    return false;
}

fn printTypeRecursive(out_interface: anytype, comptime T: type, comptime recursion_stack: []const type, comptime recursion_level: usize) !void {
    if (containsType(recursion_stack, T)) {
        try out_interface.print("{s} <recursive>", .{@typeName(T)});
        return;
    } else if (containsType(recursion_stack, ExternedStruct(T))) {
        try out_interface.print("{s} <extern-ified recursive>", .{@typeName(T)});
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

