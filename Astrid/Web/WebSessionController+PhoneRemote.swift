nonisolated struct WebPhoneRemoteSettings: Encodable {
    let enabled: Bool
    let connected: Bool
}

extension WebSessionController {
    var phoneRemoteSettings: WebPhoneRemoteSettings {
        let remote = playback.phoneRemote
        return WebPhoneRemoteSettings(enabled: remote.enabled, connected: remote.connected)
    }

    func handlePhoneRemote(_ command: String, _ payload: [String: WebJSON]?) throws -> WebJSON? {
        switch command {
        case WebBridgeCommands.playbackSetPhoneRemote:
            let fields = try Self.requireObject(payload, allowed: ["enabled"])
            playback.phoneRemote.setEnabled(try Self.boolField(fields, "enabled"))
        case WebBridgeCommands.playbackDisconnectPhoneRemote:
            _ = try Self.validateObject(payload, allowed: [])
            playback.phoneRemote.disconnect()
        case WebBridgeCommands.playbackGetPhoneRemote:
            _ = try Self.validateObject(payload, allowed: [])
        default:
            return nil
        }
        return try WebJSON.encode(phoneRemoteSettings)
    }
}
