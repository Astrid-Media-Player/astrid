//
//  ServerDiscoveryTests.swift
//  AstridTests
//

import Foundation
import Network
import Testing

@testable import Astrid

private struct ScriptedAdvertisementChecker: ServerAdvertisementChecking {
    var servers: [String: DiscoveredServer]

    func check(_ advertisement: ServerAdvertisement) async -> DiscoveredServer? {
        servers[advertisement.instanceName]
    }
}

@MainActor
struct ServerDiscoveryTests {
    private func advertisement(_ name: String, id: String) -> ServerAdvertisement {
        ServerAdvertisement(
            serverID: id, instanceName: name,
            endpoint: .service(name: name, type: "_silo._tcp", domain: "local.", interface: nil))
    }

    private func server(_ id: String, _ name: String, _ address: String) throws -> DiscoveredServer {
        DiscoveredServer(id: id, name: name, address: try #require(URL(string: address)))
    }

    /// `docs/architecture/server-discovery.md`: `v` is 1 and unknown keys are ignored.
    @Test func onlyAUsableRecordIsAnAdvertisement() {
        let endpoint = NWEndpoint.service(name: "Silo", type: "_silo._tcp", domain: "local.", interface: nil)
        func make(_ record: [String: String]) -> ServerAdvertisement? {
            ServerAdvertisement(name: "Silo", record: record, endpoint: endpoint)
        }
        #expect(make(["v": "1", "id": "s1", "later": "x"])?.serverID == "s1")
        #expect(make(["v": "2", "id": "s1"]) == nil)
        #expect(make(["v": "1"]) == nil)
        #expect(make(["v": "1", "id": ""]) == nil)
        #expect(make(["v": "1", "id": String(repeating: "a", count: 500)]) == nil)
    }

    @Test func oneDeploymentIsListedOnceAndLeavesWithItsAdvertisements() async throws {
        let first = advertisement("Silo", id: "s1")
        let copy = advertisement("Silo (2)", id: "s1")
        let other = advertisement("Attic", id: "s2")
        let impostor = advertisement("Impostor", id: "s1")
        let discovery = ServerDiscovery(checker: ScriptedAdvertisementChecker(servers: [
            "Silo": try server("s1", "Home", "http://192.168.1.20:8090"),
            "Silo (2)": try server("s1", "Home", "http://192.168.1.21:8090"),
            "Attic": try server("s2", "Attic", "http://192.168.1.30:8090")
        ]))
        discovery.update([first, copy, other, impostor])
        await waitForDownload { discovery.servers.count == 2 }
        #expect(discovery.servers.map(\.name) == ["Attic", "Home"])

        discovery.update([copy])
        #expect(discovery.servers.map(\.id) == ["s1"])
        discovery.update([])
        #expect(discovery.servers.isEmpty)
    }

    @Test func addressesAreUsableURLs() throws {
        let port = try #require(NWEndpoint.Port(rawValue: 8090))
        func url(_ host: String) -> String? {
            ServiceAddress.url(.hostPort(host: NWEndpoint.Host(host), port: port))?.absoluteString
        }
        #expect(url("192.168.1.20") == "http://192.168.1.20:8090")
        #expect(url("fd00::20") == "http://[fd00::20]:8090")
        // Only reachable with its interface, which a saved address cannot hold.
        #expect(url("fe80::1") == nil)
        #expect(url("silo.local") == nil)
    }

    @Test func anAdvertisedNameIsShownAsPlainShortText() {
        #expect(LiveServerAdvertisementChecker.displayName(" Living\u{7}\nroom ") == "Livingroom")
        #expect(LiveServerAdvertisementChecker.displayName("\n") == "Silo")
        #expect(LiveServerAdvertisementChecker.displayName(String(repeating: "a", count: 300)).count == 80)
    }
}
