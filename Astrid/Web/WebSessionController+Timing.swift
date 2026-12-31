extension WebSessionController {
    func handleTiming(_ command: String, _ payload: [String: WebJSON]?) throws -> WebJSON? {
        switch command {
        case WebBridgeCommands.playbackGetTiming:
            _ = try Self.validateObject(payload, allowed: [])
            return try WebJSON.encode(playback.timingStore.value)
        case WebBridgeCommands.playbackSetTiming:
            let fields = try Self.requireObject(payload, allowed: ["controls", "countdown"])
            guard let controls = PlayerTiming.Controls(rawValue: try Self.stringField(fields, "controls")),
                  let countdown = PlayerTiming.Countdown(rawValue: try Self.stringField(fields, "countdown")) else {
                throw WebBridgeError.invalidPayload("Unknown playback timing")
            }
            let timing = PlayerTiming(controls: controls, countdown: countdown)
            playback.timingStore.save(timing)
            playback.model?.applyTiming(timing)
            return try WebJSON.encode(timing)
        default: return nil
        }
    }
}
