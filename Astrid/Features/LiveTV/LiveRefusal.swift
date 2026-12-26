//
//  LiveRefusal.swift
//  Astrid
//
//  Why a live channel did not start, or stopped, in terms of what the viewer
//  can do about it (`docs/tv-api.md`, "Start" and "Heartbeat, state and the
//  end"). The server's `detail` is for logs and is never shown.
//

import Foundation

nonisolated enum LiveRefusal: Equatable, Sendable {
    enum Limit: String, Equatable, Sendable {
        case source, server, account
        case conversionOff = "conversion_off"
        case conversionLimit = "conversion_limit"
        case conversionTooSlow = "conversion_too_slow"
        case unknown
    }

    case streamLimit(Limit)
    /// The server cannot play this kind of stream. Never retried.
    case unsupported
    /// The server may not connect to the source until an administrator changes it.
    case sourceRefused
    case denied
    case notFound
    case stoppedByAdministrator
    case repeatingClip
    case disabled
    /// Tried again by itself at `retryAt`, or left to the viewer when nil.
    case unavailable(retryAt: Date?)
    case unreachable
    case failed

    static func from(type: String, code: String?, wait: Double, now: Date) -> LiveRefusal {
        switch type {
        case "tv_stream_limit_reached": .streamLimit(code.flatMap(Limit.init(rawValue:)) ?? .unknown)
        case "tv_unsupported_source": .unsupported
        case "tv_source_refused": .sourceRefused
        case "permission_denied": .denied
        case "tv_stream_stopped": .stoppedByAdministrator
        case "not_found": .notFound
        case "capability_disabled", "capability_unsupported": .disabled
        case "dependency_unavailable":
            code == "repeating_clip" ? .repeatingClip : .unavailable(retryAt: now.addingTimeInterval(wait))
        default: .failed
        }
    }

    /// A start that was answered `starting` and then ended. Older answers give
    /// only the reason.
    static func from(session: TVLiveSession, wait: Double, now: Date) -> LiveRefusal {
        if let refusal = session.refusal {
            return from(type: refusal.type, code: refusal.code,
                        wait: max(wait, refusal.retryAfterSeconds ?? 0), now: now)
        }
        return switch session.endReason {
        case "unsupported_source": .unsupported
        case "repeating_clip": .repeatingClip
        case "stopped_by_admin": .stoppedByAdministrator
        case "outranked": .streamLimit(.source)
        case "access_changed": .notFound
        case "upstream_lost", "ingest_ended", "server_stopping", "expired":
            .unavailable(retryAt: now.addingTimeInterval(wait))
        default: .failed
        }
    }
}

/// What the player says over a channel that shows no picture.
nonisolated struct ChannelMessage: Equatable, Sendable {
    let title: String
    let detail: String
    /// Whether another try by the viewer can help.
    var canRetry = false
    /// Astrid keeps trying by itself, so a spinner sits beside the words.
    var isWaiting = false
    /// Stands above the words when nothing is on its way.
    var icon = PhosphorIcon.Name.warningCircle
    /// The channel that was playing before a refused change.
    var returnsTo: ReturnChannel?

    struct ReturnChannel: Equatable, Sendable {
        let id: String
        let name: String
    }
}

extension ChannelMessage {
    static func refused(_ refusal: LiveRefusal) -> ChannelMessage {
        switch refusal {
        case .streamLimit(let limit) where limit != .conversionOff:
            ChannelMessage(title: L10n.string("No stream is free"), detail: limitDetail(limit), canRetry: true)
        case .notFound: unavailableChannel
        case .stoppedByAdministrator: ended("stopped_by_admin")
        case .repeatingClip: ended("repeating_clip")
        case .unavailable(let retryAt):
            ChannelMessage(
                title: L10n.string("The channel isn't answering"),
                detail: retryAt == nil
                    ? L10n.string("Astrid has stopped trying. Try again later.")
                    : L10n.string("Trying again in a moment."),
                canRetry: true, isWaiting: retryAt != nil)
        case .unreachable:
            ChannelMessage(
                title: L10n.string("The server can't be reached"),
                detail: L10n.string("Check your connection, then try again."), canRetry: true)
        case .streamLimit, .unsupported, .sourceRefused, .denied, .disabled, .failed: cannotPlay(refusal)
        }
    }

    /// Refusals that waiting does not change.
    private static func cannotPlay(_ refusal: LiveRefusal) -> ChannelMessage {
        let title = L10n.string("This channel can't be played")
        return switch refusal {
        case .streamLimit:
            ChannelMessage(title: title, detail: L10n.string(
                "It has to be converted to play here, and that is turned off for your account or this server."))
        case .unsupported:
            ChannelMessage(title: title, detail: L10n.string("Its stream is in a format this server cannot play."))
        case .sourceRefused:
            ChannelMessage(title: title, detail: L10n.string(
                "The server can't connect to its source until an administrator changes it."))
        case .denied:
            ChannelMessage(
                title: title, detail: L10n.string("Your account isn't allowed to start it right now."), canRetry: true)
        case .disabled:
            ChannelMessage(
                title: L10n.string("Live channels aren't available"),
                detail: L10n.string("They are turned off on this server."))
        default:
            ChannelMessage(
                title: L10n.string("The channel didn't start"),
                detail: L10n.string("Something went wrong while opening it."), canRetry: true)
        }
    }

    private static func limitDetail(_ limit: LiveRefusal.Limit) -> String {
        switch limit {
        case .source:
            L10n.string("This channel's source is playing as many channels as it can. Try again when someone stops watching.")
        case .server:
            L10n.string("The server is playing as many live channels as it can. Try again when someone stops watching.")
        case .account:
            L10n.string("Your account has reached its stream limit. Stop a stream on another device, then try again.")
        case .conversionLimit, .conversionTooSlow:
            L10n.string("This channel has to be converted to play here, and the server is at its limit. Try again later.")
        case .conversionOff, .unknown:
            L10n.string("Try again when someone stops watching.")
        }
    }

    /// Why a session that was playing ended for good.
    static func ended(_ reason: String) -> ChannelMessage {
        if ["access_changed", "profile_changed", "signed_out"].contains(reason) {
            return ChannelMessage(
                title: L10n.string("The channel stopped"),
                detail: L10n.string("This profile can no longer watch this channel or what is on it now."))
        }
        let detail = switch reason {
        case "source_changed": L10n.string("An administrator changed this channel.")
        case "stopped_by_admin": L10n.string("An administrator stopped this stream. You can tune in again.")
        case "outranked": L10n.string("The live stream limit was reached. Try again later.")
        case "repeating_clip":
            L10n.string("Its source is sending a repeating clip, which usually means the account behind it has expired or is at its limit.")
        case "replaced": L10n.string("This player started another channel.")
        case "expired": L10n.string("It stopped after no sign of anyone watching.")
        default: L10n.string("The channel was interrupted and didn't come back.")
        }
        return ChannelMessage(title: L10n.string("The channel stopped"), detail: detail, canRetry: true)
    }

    static var unavailableChannel: ChannelMessage {
        ChannelMessage(
            title: L10n.string("This channel isn't available"),
            detail: L10n.string("It may have been removed, or it isn't part of this profile's channels."))
    }

    static var nothingPlaying: ChannelMessage {
        ChannelMessage(
            title: L10n.string("Nothing playing right now"),
            detail: L10n.string("The channel starts by itself when something comes on."), isWaiting: true)
    }

    static var betweenPrograms: ChannelMessage {
        ChannelMessage(
            title: L10n.string("Nothing playing right now"),
            detail: L10n.string("The next programme starts soon."), isWaiting: true)
    }

    static var programFailed: ChannelMessage {
        ChannelMessage(
            title: L10n.string("This programme can't be played right now"),
            detail: L10n.string("The channel continues with the next programme."), canRetry: true, isWaiting: true)
    }

    static var retrying: ChannelMessage {
        ChannelMessage(
            title: L10n.string("Can't reach the channel"),
            detail: L10n.string("Trying again in a moment."), canRetry: true, isWaiting: true)
    }

    static var pausedTooLong: ChannelMessage {
        ChannelMessage(
            title: L10n.string("The channel was paused for too long"),
            detail: L10n.string("Try again to pick it up where it is now."), canRetry: true, icon: .pauseFill)
    }
}
