//
//  Fixtures/
//
//  Response bodies copied from Silo Server's committed contract fixtures at
//  contracts/api/v2/fixtures/. They are the server's own generated answers, so
//  they test Astrid against the published contract rather than a guess.
//

import Foundation

enum SiloContractFixture: String {
    case deviceStart = "start_device_login_ok"
    case deviceApproval = "poll_device_login_ok"
    case serverIdentityOK = "server_identity_ok"
    case systemInfoOK = "get_system_info_ok"
    case setupStatusOK = "get_setup_status_ok"
    case authenticationRequired = "authentication_required"
    case notFound = "not_found"
    case wrappedCapabilities = "get_wrapped_capabilities_ok"
    case wrappedReport = "get_wrapped_ok"
    case wrappedProfileLocked = "get_wrapped_profile_locked"
    case wrappedInvitation = "update_wrapped_invitation_ok"

    /// The fixture's body. A missing fixture is a broken test bundle, not a
    /// network condition.
    func data() throws -> Data {
        guard let url = Bundle(for: FixtureBundleMarker.self).url(forResource: rawValue, withExtension: "json") else {
            throw FixtureError.missing(rawValue)
        }
        return try Data(contentsOf: url)
    }

    enum FixtureError: Error {
        case missing(String)
    }
}

private final class FixtureBundleMarker {}
