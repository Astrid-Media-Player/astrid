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
    /// Astrid is trying again by itself, so a spinner sits above the words.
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
            ChannelMessage(title: L10n.string("No streams available"), detail: limitDetail(limit), canRetry: true)
        case .notFound: unavailableChannel
        case .stoppedByAdministrator: ended("stopped_by_admin")
        case .repeatingClip: ended("repeating_clip")
        case .unavailable(let retryAt):
            ChannelMessage(
                title: L10n.string("Can't reach this channel"),
                detail: retryAt == nil
                    ? L10n.string("Astrid has been trying for 10 minutes. Try again later.")
                    : L10n.string("Trying again in a moment."),
                canRetry: true, isWaiting: retryAt != nil)
        case .unreachable:
            ChannelMessage(
                title: L10n.string("Can't reach your server"),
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
                "Your server would need to convert it first, and that's turned off."))
        case .unsupported:
            ChannelMessage(title: title, detail: L10n.string("Your server doesn't support its format."))
        case .sourceRefused:
            ChannelMessage(title: title, detail: L10n.string(
                "Your server isn't allowed to connect to its source. Your server admin can change that."))
        case .denied:
            ChannelMessage(
                title: title, detail: L10n.string("Your account doesn't have permission to watch it right now."), canRetry: true)
        case .disabled:
            ChannelMessage(
                title: L10n.string("Live channels aren't available"),
                detail: L10n.string("They're turned off on your server."))
        default:
            ChannelMessage(
                title: L10n.string("The channel didn't start"),
                detail: L10n.string("Your server didn't give a reason."), canRetry: true)
        }
    }

    private static func limitDetail(_ limit: LiveRefusal.Limit) -> String {
        switch limit {
        case .source:
            L10n.string("This channel's source has reached its limit. Try again when someone else stops watching.")
        case .server:
            L10n.string("Your server has reached its limit for live channels. Try again when someone else stops watching.")
        case .account:
            L10n.string("Your account has reached its stream limit. Stop watching on another device, then try again.")
        case .conversionLimit, .conversionTooSlow:
            L10n.string("Your server has to convert this channel and is too busy right now. Try again later.")
        case .conversionOff, .unknown:
            L10n.string("Try again when someone else stops watching.")
        }
    }

    /// Why a session that was playing ended for good.
    static func ended(_ reason: String) -> ChannelMessage {
        if ["access_changed", "profile_changed", "signed_out"].contains(reason) {
            return ChannelMessage(
                title: L10n.string("The channel stopped"),
                detail: L10n.string("This profile can't watch it any more."))
        }
        let detail = switch reason {
        case "source_changed": L10n.string("Your server admin changed this channel.")
        case "stopped_by_admin": L10n.string("Your server admin stopped it.")
        case "outranked": L10n.string("The limit for live streams was reached. Try again later.")
        case "repeating_clip":
            L10n.string(
                "Its source keeps repeating the same clip. Its account has usually expired or reached its limit.")
        case "replaced": L10n.string("Another channel was started in this player.")
        case "expired": L10n.string("Your server lost contact with Astrid.")
        default: L10n.string("The stream cut out and didn't come back.")
        }
        return ChannelMessage(title: L10n.string("The channel stopped"), detail: detail, canRetry: true)
    }

    static var unavailableChannel: ChannelMessage {
        ChannelMessage(
            title: L10n.string("This channel isn't available"),
            detail: L10n.string("It may have been removed, or this profile may not have access."))
    }

    static var nothingPlaying: ChannelMessage {
        ChannelMessage(
            title: L10n.string("Nothing on right now"),
            detail: L10n.string("Astrid will start playing when something comes on."), icon: .info)
    }

    static var betweenPrograms: ChannelMessage {
        ChannelMessage(
            title: L10n.string("Nothing on right now"),
            detail: L10n.string("The next programme starts soon."), icon: .info)
    }

    static var programFailed: ChannelMessage {
        ChannelMessage(
            title: L10n.string("Can't play this programme"),
            detail: L10n.string("Astrid will keep trying until the next one starts."), canRetry: true, isWaiting: true)
    }

    /// The server will answer the same until something else is on.
    static func programRefused(_ reason: String) -> ChannelMessage {
        ChannelMessage(
            title: L10n.string("Can't play this programme"),
            detail: L10n.string("{reason} The next programme will start by itself.", arguments: ["reason": reason]),
            canRetry: true)
    }

    static var retrying: ChannelMessage {
        ChannelMessage(
            title: L10n.string("Can't reach this channel"),
            detail: L10n.string("Trying again in a moment."), canRetry: true, isWaiting: true)
    }

    static var pausedTooLong: ChannelMessage {
        ChannelMessage(
            title: L10n.string("The channel was paused for too long"),
            detail: L10n.string("Try again to rejoin it live."), canRetry: true, icon: .pauseFill)
    }
}
