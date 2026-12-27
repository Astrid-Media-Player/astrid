//
//  SaturatingInteger.swift
//  Astrid
//

import Foundation

nonisolated extension FixedWidthInteger {
    /// The whole part of `value`, held to this type's range, with NaN as zero.
    ///
    /// `Int(_: Double)` stops the process for NaN, infinity and anything out of
    /// range. JSON can carry such numbers, so one from a server, a saved
    /// manifest or a bridge payload must be converted through this.
    init(saturating value: Double) {
        guard !value.isNaN else {
            self = 0
            return
        }
        if let exact = Self(exactly: value.rounded(.towardZero)) {
            self = exact
        } else {
            self = value < 0 ? .min : .max
        }
    }
}
