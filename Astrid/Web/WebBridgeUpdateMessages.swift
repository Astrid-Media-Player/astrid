//
//  WebBridgeUpdateMessages.swift
//  Astrid
//

extension WebBridgeCommands {
    /// `updates.getAutomaticChecks`: whether Astrid checks for stable update
    /// releases on launch (`SPUUpdater.automaticallyChecksForUpdates`).
    static let updatesGetAutomaticChecks = "updates.getAutomaticChecks"

    /// `updates.setAutomaticChecks`: turns automatic update checks on or off.
    static let updatesSetAutomaticChecks = "updates.setAutomaticChecks"
}
