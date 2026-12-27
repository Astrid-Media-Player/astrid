//
//  AppIdentityTests.swift
//  AstridTests
//

@testable import Astrid
import Foundation
import Testing

@Suite("App identity")
struct AppIdentityTests {
    private let production = AppIdentity(bundleIdentifier: "lewislarsen.Astrid")
    private let debug = AppIdentity(bundleIdentifier: "lewislarsen.Astrid.debug")

    @Test("the released app keeps its existing Keychain service")
    func productionKeepsItsCredentials() {
        #expect(production.isProduction)
        #expect(production.credentialService == "Astrid.Silo.Sessions")
    }

    @Test("other builds never use the released app's Keychain service")
    func otherBuildsHaveTheirOwnCredentials() {
        let services = [debug, AppIdentity(bundleIdentifier: nil)].map(\.credentialService)
        #expect(!services.contains(production.credentialService))
        #expect(Set(services).count == services.count)
    }

    @Test("Debug builds do not carry the released app's identifier")
    func debugBuildIsNotProduction() {
        #expect(!AppIdentity.current.isProduction)
        #expect(Bundle.main.bundleIdentifier?.hasPrefix("lewislarsen.Astrid.debug") == true)
    }

    @Test("only the released app moves downloads out of the shared Downloads folder")
    func sharedDownloadsBelongToProduction() {
        #expect(OfflineDownloadStore.legacyRoots(for: production)
            == [OfflineDownloadStore.previousDefaultRoot, OfflineDownloadStore.legacyRoot])
        #expect(OfflineDownloadStore.legacyRoots(for: debug) == [OfflineDownloadStore.legacyRoot])
    }
}
