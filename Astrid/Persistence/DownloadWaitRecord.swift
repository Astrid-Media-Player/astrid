import Foundation
import SwiftData

/// A deferred download operation scoped to the server and acting profile.
/// Any payload describes the operation and excludes credentials.
enum AstridSchemaV9DownloadWaitRecord {
    @Model
    final class DownloadWaitRecord {
        #Unique<DownloadWaitRecord>([\.serverURL, \.profileID, \.key])
        var serverURL: String
        var profileID: String
        var key: String
        var retryAt: Date
        var payload: Data?

        init(serverURL: String, profileID: String, key: String, retryAt: Date, payload: Data? = nil) {
            self.serverURL = serverURL
            self.profileID = profileID
            self.key = key
            self.retryAt = retryAt
            self.payload = payload
        }
    }
}

typealias DownloadWaitRecord = AstridSchemaV9DownloadWaitRecord.DownloadWaitRecord
