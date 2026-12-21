//
//  SiloEntryPointTests.swift
//  AstridTests
//

import Testing

@testable import Astrid

struct SiloEntryPointTests {
    @Test
    func everyEntryPointIsADocumentedV2Path() {
        let entryPoints: [SiloAPIEntryPoint] = [.systemInfo, .setupStatus, .serverIdentity, .refreshSession]
        #expect(entryPoints.allSatisfy { $0.path.hasPrefix("/api/v2/") })
    }

    @Test
    func requestURLsKeepTheSavedPathPrefix() {
        #expect(SiloAPIEntryPoint.setupStatus.path == "/api/v2/system/setup")
        #expect(SiloAPIEntryPoint.serverIdentity.path == "/api/v2/system/identity")
    }
}
