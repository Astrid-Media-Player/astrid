//
//  SubtitleOperationResult.swift
//  Astrid
//

import Foundation

/// The outcome of one subtitle operation step: its value, or the outcome the
/// dialog shows instead.
nonisolated enum SubtitleOperationResult<Value> {
    case success(Value)
    case failure(SubtitleAddOutcome)
}
