//
//  PlaybackStallAccounting+Summary.swift
//  Astrid
//

import Foundation

extension PlaybackStallAccounting {
    /// The `plan_summary` diagnostics, in the contract's own keys. `headroom_kbps`
    /// travels only with a clean window of at least two minutes.
    func diagnostics(
        deliveredKbps: Int?,
        throughputKbps: Int? = nil,
        headroomKbps: Int? = nil,
        mode: PlaybackPromptSettings.BufferingQualityMode = .always
    ) -> [String: String] {
        var values: [String: String] = [
            "played_ms": String(Int(playedSeconds * 1000)),
            "stall_count": String(stallCount),
            "stall_total_ms": String(Int(totalStalledSeconds * 1000)),
            "stall_longest_ms": String(Int(longestStallSeconds * 1000)),
            "buffering_mode": mode.rawValue,
            "buffering_action": action,
            "stall_basis": "playing"
        ]
        if let deliveredKbps { values["delivered_kbps"] = String(deliveredKbps) }
        if let throughputKbps { values["throughput_kbps"] = String(throughputKbps) }
        if cleanPlayedSeconds * 1000 >= Double(Self.minimumCleanPlayedMs) {
            values["clean_played_ms"] = String(Int(cleanPlayedSeconds * 1000))
            if let headroomKbps { values["headroom_kbps"] = String(headroomKbps) }
        }
        return values
    }
}
