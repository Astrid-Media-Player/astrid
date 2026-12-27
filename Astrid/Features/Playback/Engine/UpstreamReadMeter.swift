//
//  UpstreamReadMeter.swift
//  Astrid
//

import Darwin
import Foundation

/// What the engine's source reader received from the Silo origin, for the
/// buffering-quality evidence: when the plan's media data last arrived, and the
/// rate it arrived at.
///
/// On a direct play AetherEngine reads the origin itself and publishes the
/// total bytes it pulled (`LiveTelemetry.demuxerBytesFetched`) once a second.
/// The meter takes those ticks. It mirrors the official Apple client's rules:
///
/// - A tick that saw bytes counts as receiving for its whole interval, and
///   each tick is charged at least the interval before it, so a second's bytes
///   are never charged to a fraction of one: the rate is a lower bound, never
///   an overstatement.
/// - A tick more than 3 s after the previous one (the app was suspended, the
///   main thread held up) says nothing about how long its bytes took and stays
///   out of the rate.
/// - A tick in which another reader of the source (a subtitle prefetch) may
///   have shared the link stays out of the plan's own rate; what the link
///   carried over it is the device's receive count instead
///   (`InterfaceReceiveCounter`), which is what a lowering sends as
///   `observed_throughput_kbps`.
///
/// Holds no clock and performs no I/O.
nonisolated struct UpstreamReadMeter: Equatable, Sendable {
    /// A plan's rate needs at least this much receiving time.
    static let minimumReceivingMilliseconds = 1_000
    /// Headroom needs this many media reads of at least this size, so a few
    /// small or lucky bursts never count as a link that has recovered.
    static let minimumHeadroomReads = 8
    static let minimumHeadroomReadBytes: Int64 = 256 * 1024
    /// A tick this long after the one before does not count.
    static let maximumTickIntervalMilliseconds = 3_000

    private struct LastTick: Equatable {
        let bytes: Int64
        let atMilliseconds: Int
        let intervalMilliseconds: Int
        let shared: Bool
        let deviceBytes: Int64?
    }

    private var last: LastTick?
    private var receivedBytes: Int64 = 0
    private var receivingMilliseconds: Int = 0
    private var cleanReceivedBytes: Int64 = 0
    private var cleanReceivingMilliseconds: Int = 0
    private var cleanReads = 0
    private var cleanRestartedSinceTick = false
    private var arrivedBytes: Int64 = 0
    private var arrivingMilliseconds: Int = 0
    private var sharedDeviceBytes: Int64 = 0
    private var sharedReaderBytes: Int64 = 0
    private var sharedMilliseconds: Int = 0

    /// Takes one telemetry tick: the reader's lifetime total, or nil when the
    /// load has none. `deviceBytes` is the device's receive count at the same
    /// moment, when available.
    @discardableResult
    mutating func note(
        totalBytes: Int64?,
        atMilliseconds now: Int,
        shared: Bool = false,
        deviceBytes: Int64? = nil
    ) -> Bool {
        let crossesCleanRestart = cleanRestartedSinceTick
        cleanRestartedSinceTick = false
        guard let totalBytes else {
            last = nil
            return false
        }
        guard let previous = last, totalBytes >= previous.bytes else {
            // A new reader or the first tick is a baseline, not a measurement.
            last = LastTick(bytes: totalBytes, atMilliseconds: now, intervalMilliseconds: 0,
                            shared: shared, deviceBytes: deviceBytes)
            return totalBytes > 0
        }
        let interval = max(0, now - previous.atMilliseconds)
        let inTime = interval <= Self.maximumTickIntervalMilliseconds
        last = LastTick(bytes: totalBytes, atMilliseconds: now,
                        intervalMilliseconds: inTime ? interval : 0,
                        shared: shared, deviceBytes: deviceBytes)
        let delta = totalBytes - previous.bytes
        guard delta > 0 else { return false }
        if inTime {
            let charged = max(interval, previous.intervalMilliseconds)
            arrivedBytes += delta
            arrivingMilliseconds += charged
            if !shared, !previous.shared {
                receivedBytes += delta
                receivingMilliseconds += charged
                if !crossesCleanRestart, delta >= Self.minimumHeadroomReadBytes {
                    cleanReads += 1
                    cleanReceivedBytes += delta
                    cleanReceivingMilliseconds += charged
                }
            } else if let deviceBytes, let before = previous.deviceBytes {
                sharedDeviceBytes += deviceBytes - before
                sharedReaderBytes += delta
                sharedMilliseconds += charged
            }
        }
        return true
    }

    /// A plan was adopted: its books start empty.
    mutating func planAdopted() {
        receivedBytes = 0
        receivingMilliseconds = 0
        cleanReceivedBytes = 0
        cleanReceivingMilliseconds = 0
        cleanReads = 0
        cleanRestartedSinceTick = false
        arrivedBytes = 0
        arrivingMilliseconds = 0
        sharedDeviceBytes = 0
        sharedReaderBytes = 0
        sharedMilliseconds = 0
    }

    /// The clean window restarted: nothing from before it counts toward
    /// headroom, including the next tick, whose bytes may have arrived before
    /// the restart.
    mutating func resetRecovery() {
        cleanReceivedBytes = 0
        cleanReceivingMilliseconds = 0
        cleanReads = 0
        cleanRestartedSinceTick = true
    }

    /// The plan's `throughput_kbps`: bytes it received over the time it spent
    /// receiving, once that reaches one second. Never the media's bitrate.
    var throughputKbps: Int? {
        rate(bytes: receivedBytes, overMilliseconds: receivingMilliseconds)
    }

    /// The clean window's rate as `headroom_kbps`.
    var headroomKbps: Int? {
        guard cleanReads >= Self.minimumHeadroomReads else { return nil }
        return rate(bytes: cleanReceivedBytes, overMilliseconds: cleanReceivingMilliseconds)
    }

    /// What the link delivered while the plan's media arrived: the counted
    /// reader's bytes over the ticks it had the link alone, and the device's
    /// received bytes over those another reader may have shared. The device
    /// count includes the device's other traffic, so it can read above what
    /// the plan got — never above what the link carried — and it can veto a
    /// measured rate below the delivered bitrate.
    var linkThroughputKbps: Int? {
        let counted = sharedDeviceBytes >= sharedReaderBytes
        return rate(
            bytes: receivedBytes + (counted ? sharedDeviceBytes : 0),
            overMilliseconds: receivingMilliseconds + (counted ? sharedMilliseconds : 0))
    }

    /// The counted reader's rate over every tick that received, shared ticks
    /// included: a lower bound on what the plan's media arrived at, for
    /// evidence of a slow link only.
    var arrivalLowerBoundKbps: Int? {
        rate(bytes: arrivedBytes, overMilliseconds: arrivingMilliseconds)
    }

    private func rate(bytes: Int64, overMilliseconds milliseconds: Int) -> Int? {
        guard milliseconds >= Self.minimumReceivingMilliseconds else { return nil }
        return Self.reportable(kbps: bytes * 8 / Int64(milliseconds))
    }

    /// A measured rate as the API takes it: nil below 100 kbps, capped at
    /// 1,000,000 kbps.
    static func reportable(kbps: Int64) -> Int? {
        guard kbps >= Int64(BandwidthProbeMeter.minimumKbps) else { return nil }
        return Int(min(kbps, Int64(BandwidthProbeMeter.maximumKbps)))
    }
}

/// What this device has received on its Wi-Fi, Ethernet and cellular
/// interfaces, from the kernel's per-interface counters: the link's delivery
/// to the device, whichever connection or reader took it. Loopback stays out,
/// so AVPlayer's reads from a local engine do not count, and so do tunnels,
/// whose traffic a physical interface carries as well. The counters are 32
/// bits and wrap at 4 GiB; each wrap is undone between reads.
nonisolated struct InterfaceReceiveCounter: Equatable, Sendable {
    private var last: [String: UInt32] = [:]
    private var total: Int64 = 0

    /// The running total since the first read, or nil when the kernel reports
    /// no counter.
    mutating func read() -> Int64? {
        advance(Self.sample())
    }

    /// Takes one sample of each interface's counter. An interface new since
    /// the last sample adds nothing until its next one.
    mutating func advance(_ counts: [String: UInt32]) -> Int64? {
        defer { last = counts }
        guard !counts.isEmpty else { return nil }
        for (name, count) in counts {
            if let previous = last[name] {
                total += Int64(count &- previous)
            }
        }
        return total
    }

    private static func sample() -> [String: UInt32] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [:] }
        defer { freeifaddrs(head) }
        var counts: [String: UInt32] = [:]
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = entry.pointee
            guard interface.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
                  let data = interface.ifa_data else { continue }
            let name = String(cString: interface.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("pdp_ip") else { continue }
            counts[name] = data.assumingMemoryBound(to: if_data.self).pointee.ifi_ibytes
        }
        return counts
    }
}
