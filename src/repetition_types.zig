//! # Repetition Types
//! This module contains generic bounded repetition types that are used in multiple areas (AST, codegen, VM)
pub const RepeaterType = enum {
    greedy,
    lazy,
    possessive,
};

/// The upper range of a repetition; unbounded means there is no upper limit.
/// This type appears in the AST and in VM repetition matching operations.
pub const RepetitionBoundType = union(enum) {
    bounded: usize,
    unbounded: void,
    pub fn equals(self: *const RepetitionBoundType, other: RepetitionBoundType) bool {
        if (@intFromEnum(self.*) != @intFromEnum(other)) {
            return false;
        }
        switch (self.*) {
            .bounded => |bound| {
                if (bound != other.bounded) {
                    return false;
                }
            },
            .unbounded => {},
        }
        return true;
    }
};

/// A comprehensive repetition range, specifying the smallest matching range and the largest matching range bound.
pub const RepetitionRangeType = struct {
    min: usize,
    max: RepetitionBoundType,
    pub fn equals(self: *const RepetitionRangeType, other: RepetitionRangeType) bool {
        if (self.min != other.min) {
            return false;
        }
        if (!self.max.equals(other.max)) {
            return false;
        }
        return true;
    }
};

/// Comparison enum for specifying in the comparison function which 
/// comparison operator should be used.
pub const ComparisonType = enum { LT, LE, EQ, GT, GE };

/// Compares a usize to a repetition bound.
pub fn repetitionCountCmp(count: usize, max: RepetitionBoundType, cmp: ComparisonType) bool {
    switch (max) {
        .bounded => |bounded_max| {
            switch (cmp) {
                .LT => {
                    return count < bounded_max;
                },
                .LE => {
                    return count <= bounded_max;
                },
                .EQ => {
                    return count == bounded_max;
                },
                .GT => {
                    return count > bounded_max;
                },
                .GE => {
                    return count >= bounded_max;
                },
            }
        },
        .unbounded => {
            switch (cmp) {
                .LT, .LE => {
                    return true;
                },
                .GT, .GE, .EQ => {
                    return false;
                },
            }
        },
    }
}
