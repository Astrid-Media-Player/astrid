//
//  DownloadStoragePreference.swift
//  Astrid
//
//  App-wide chosen download folder and its sandbox security-scoped bookmark.
//

import Foundation
import SwiftData

enum AstridSchemaV8DownloadStoragePreference {
    @Model
    final class DownloadStoragePreference {
        @Attribute(.unique) var key: String
        var directoryPath: String?
        var bookmark: Data?

        init(key: String = "downloadStorage", directoryPath: String? = nil, bookmark: Data? = nil) {
            self.key = key
            self.directoryPath = directoryPath
            self.bookmark = bookmark
        }
    }
}

typealias DownloadStoragePreference = AstridSchemaV8DownloadStoragePreference.DownloadStoragePreference
