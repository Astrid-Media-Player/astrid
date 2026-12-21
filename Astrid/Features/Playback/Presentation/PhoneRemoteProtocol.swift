import Foundation

/// SiloControl v2. Decode only the fields needed for controlling an existing player.
enum PhoneRemoteProtocol {
    struct Message: Decodable {
        let type: String
        let version: Int
        let hello: Greeting?
        let control: Control?
        let handoffOffer: Offer?
    }

    struct Offer: Decodable {
        let requestId: String
    }

    struct Greeting: Codable {
        let role: String
        let deviceName: String
        let deviceId: String
        let serverId: String?
        let supportedVersions: [Int]

        func accepts(server: String) -> Bool {
            role == "phone" && supportedVersions.contains(2) && serverId == server && !deviceId.isEmpty
        }
    }

    struct Control: Decodable {
        let name: String
        let seconds: Double?
        let volume: Double?
        let enabled: Bool?
        let speed: Double?

        private func applySpeed(to model: PlayerModel) {
            if let speed, model.speedChoices.contains(speed) { model.setSpeed(speed) }
        }

        func apply(to model: PlayerModel) {
            switch name {
            case "play" where !model.wantsToPlay, "pause" where model.wantsToPlay, "play_pause":
                model.togglePlayback()
            case "stop": model.stopPlayback()
            case "seek":
                if let seconds, model.scrubbableDuration != nil {
                    model.seek(toSourcePosition: seconds)
                }
            case "set_volume":
                if let volume, (0 ... 1).contains(volume) { model.setVolume(volume) }
            case "set_muted":
                if let enabled, enabled != model.isMuted { model.toggleMute() }
            case "set_playback_speed":
                applySpeed(to: model)
            default: break
            }
        }
    }

    struct State: Encodable {
        let contentId: String
        let title: String
        let subtitle: String?
        let isPlaying: Bool
        let isLoading: Bool
        let isBuffering: Bool
        let currentTime: Double
        let duration: Double
        let playbackSpeed: Double
        let volume: Double
        let isMuted: Bool
        let audioTracks: [String] = []
        let subtitleTracks: [String] = []
        let qualityOptions: [String] = []
        let activeQualityId = "auto"
        let isQualitySwitching = false
        let videoGravity = "fit"
        let hdrEnabled = false
        let supportsVideoGravity = false
        let supportsHDRToggle = false
        let hasNextEpisode = false

        init(model: PlayerModel, item: String) {
            contentId = item
            title = model.title
            subtitle = model.subtitle
            isPlaying = model.isPlaying
            isLoading = model.stage == .connecting || model.stage == .preparing
            isBuffering = model.stage == .buffering || model.stage == .rebuffering
            currentTime = model.positionSeconds
            duration = model.durationSeconds ?? 0
            playbackSpeed = model.speed
            volume = model.volume
            isMuted = model.isMuted
        }
    }

    struct Reply: Encodable {
        let type: String
        let version = 2
        var hello: Greeting?
        var state: State?
        var handoffCancel: [String: String]?

        func frame() throws -> Data {
            let body = try JSONEncoder().encode(self)
            var size = UInt32(body.count).bigEndian
            return Data(bytes: &size, count: 4) + body
        }
    }

    static func length(_ header: Data) -> Int? {
        guard header.count == 4 else { return nil }
        let size = header.reduce(0) { $0 * 256 + Int($1) }
        return (1 ... 65536).contains(size) ? size : nil
    }

    static func serverID(_ url: URL) -> String {
        let origin = url.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return Data(origin.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

extension PhoneRemoteProtocol.Message {
    enum CodingKeys: String, CodingKey {
        case type, hello, control, handoffOffer
        case version = "v"
    }
}

extension PhoneRemoteProtocol.Reply {
    enum CodingKeys: String, CodingKey {
        case type, hello, state, handoffCancel
        case version = "v"
    }
}
