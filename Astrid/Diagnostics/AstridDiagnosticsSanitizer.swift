//
//  AstridDiagnosticsSanitizer.swift
//  Astrid
//
//  Allowlist validation for every dynamic diagnostic value. Unknown or
//  malformed values are omitted rather than repaired: diagnostic completeness
//  never wins over privacy.
//

import Foundation

nonisolated enum AstridDiagnosticsLimits {
    static let schemaVersion = 1
    static let maximumFieldLength = 96
    static let maximumLineLength = 120
    static let maximumReportLines = 60
    static let maximumReportBytes = 4096
    static let maximumErrorEntries = 8
    static let maximumStoredIssueEntries = 64
    static let maximumDisplayedCount = 999
    static let recentErrorWindow: TimeInterval = 30 * 60
}

nonisolated enum AstridDiagnosticsSanitizer {
    /// Every operation name currently used with `SiloDiagnostics`. Unknown
    /// names are dropped so a future call site cannot accidentally make an
    /// interpolated value public.
    private static let allowedOperationNames: Set<String> = [
        "GET", "POST", "PUT", "PATCH", "DELETE",
        "addAccountPassword", "addCollectionItem", "artwork.fetch", "artwork.resolve",
        "bandwidthProbe", "changePassword", "clearDeviceSettings", "completeOAuthLogin",
        "createCollection", "createEventsSocketTicket", "createPlaybackControlSocketTicket",
        "createProfile", "createThemeSongPlayback", "deleteAccountIdentity", "deleteCollection",
        "deleteCollectionImage", "deleteProfile", "deleteSession", "discovery",
        "dismissHomeItem", "downloadSubtitle", "forgetDevice",
        "getAccountPasswordCapability", "getAdminJob", "getAppKeySessionAccess",
        "getAvatarCatalog", "getCalendar", "getCatalogFilters", "getCatalogItemsBatch",
        "getCatalogSearchCapabilities", "getCollection",
        "getCollectionCapabilities", "getCollectionItems", "getCollectionItemsOrder",
        "getCollectionOrder", "getCurrentUser", "getDeviceLoginCapability",
        "getDownloadCapability", "getHomeLayout", "getHomeSectionItems", "getLibraryJob",
        "getLoginSessionCapabilities", "getMedia", "getOAuthHandshakeCapabilities",
        "getOverlayConfig", "getPasswordPolicy", "getPlaybackCapabilities",
        "getPlaybackConnection", "getProviderLogout", "getRequestStatus",
        "getScanCapabilities", "getServerIdentity", "getSetupStatus", "getSubtitleArtifact",
        "getSubtitleProviderStatus", "getSystemInfo", "getThemeSongsCapability",
        "getUserLibrariesCapabilities", "getWrapped", "getWrappedCapabilities", "home.dismiss",
        "library.cancelRefresh", "library.refreshMetadata", "library.scan",
        "listAccountIdentities", "listAdminJobs", "listAppKeys", "listAuthProviders",
        "listCatalogItemCollections", "listCatalogItems", "listCollectionTemplates",
        "listCollections", "listDevices", "listLibraries", "listMyMDBListLists",
        "listProfiles", "listServerCollections", "listSessions", "listStoredSubtitles",
        "listTopMDBListLists", "listUserLibraries", "logout",
        "metadata.itemRefresh", "previewCollection", "queryCatalogLetters",
        "refreshAdminItemMetadata", "refreshLibraryMetadata", "refreshSession",
        "removeCollectionItem", "reorderCollectionItems", "reorderCollections",
        "replanPlayback", "reportBandwidthProbe", "reportPlaybackProgress",
        "reportRouteEvent", "resetLearnedLimit", "revokeAppDeviceKey",
        "searchMDBListLists", "searchSubtitles", "startLibraryScan", "startPlayback",
        "stopPlayback", "syncCollection", "updateCollection", "updateDevice",
        "updateProfile", "updateSettingValue", "updateSubtitlePreference", "updateWrappedInvitation",
        "uploadCollectionPoster", "uploadSubtitle", "verifyProfilePIN"
    ]

    private static let containers: [String: String] = [
        "mp4": "MP4", "mov": "MOV", "m4v": "M4V", "ts": "TS", "m2ts": "M2TS",
        "mpegts": "TS", "mts": "MTS", "mkv": "MKV", "matroska": "MKV",
        "webm": "WEBM", "avi": "AVI", "wmv": "WMV", "flv": "FLV", "ogg": "OGG",
        "hls": "HLS", "mp3": "MP3"
    ]

    private static let videoCodecs: Set<String> = {
        let native = VideoCodec.allCases.map(\.wireName)
        let software = DecodeCapabilities.softwareDecodeEnvelopes.map(\.codec)
        return Set(native + software + ["h265", "mpeg2", "xvid", "divx", "wmv3", "avc"])
    }()

    private static let audioCodecs: Set<String> = {
        Set(DecodeCapabilities.audioCodecInventory + [
            "e-ac3", "dtshd", "dts-hd", "pcm_s32le", "pcm_s16be", "pcm_s24be",
            "pcm_s32be", "pcm_f32le", "aac_latm", "mp3float"
        ])
    }()

    /// Only Silo reports short Git revisions and dirty builds. Keep these
    /// out of the client version allowlist and never export a full revision.
    static func safeServerVersion(_ raw: String?) -> String? {
        guard let raw else { return nil }
        if raw == "unavailable" { return raw }
        if raw.wholeMatch(of: /[0-9a-f]{8}(?:\+dirty)?/) != nil { return raw }
        if raw.hasSuffix("+dirty") {
            let release = raw.dropLast("+dirty".count)
            guard release.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+(?:-(?:beta|rc)\.[0-9]+)?/) != nil,
                  safeVersion(String(release)) != nil else { return nil }
            return raw
        }
        return safeVersion(raw)
    }

    static func safeVersion(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 24 else { return nil }
        let pieces = value.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard let base = pieces.first, isNumericVersion(base) else { return nil }
        if pieces.count == 2 {
            guard isAllowedVersionChannel(pieces[1]) else { return nil }
        }
        return value
    }

    static func safeBuild(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 12 else { return nil }
        guard value.unicodeScalars.allSatisfy({ (48...57).contains($0.value) }) else { return nil }
        return value
    }

    static func safeOSVersion(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 12 else { return nil }
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        for part in parts {
            guard (1...3).contains(part.count),
                  part.unicodeScalars.allSatisfy({ (48...57).contains($0.value) })
            else { return nil }
        }
        return value
    }

    static func safeOperation(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 40, allowedOperationNames.contains(value) else { return nil }
        return value
    }

    static func safeStatus(_ status: Int?) -> Int? {
        guard let status, (100...599).contains(status) else { return nil }
        return status
    }

    static func safeURLErrorCode(_ code: Int?) -> Int? {
        guard let code, (-3000...(-1)).contains(code) else { return nil }
        return code
    }

    static func safeContainer(_ raw: String?) -> String? {
        guard let raw else { return nil }
        return containers[raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()]
    }

    static func safeVideoCodec(_ raw: String?) -> String? {
        safeToken(raw, in: videoCodecs)
    }

    static func safeAudioCodec(_ raw: String?) -> String? {
        safeToken(raw, in: audioCodecs)
    }

    static func boundedField(_ text: String) -> String {
        let limit = AstridDiagnosticsLimits.maximumFieldLength
        guard text.count > limit else { return text }
        return String(text.prefix(limit - 1)) + "…"
    }

    static func currentEnvironment() -> AstridDiagnosticsEnvironment {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        var environment = AstridDiagnosticsEnvironment()
        environment.appVersion = safeVersion(SiloClientIdentity.version)
        environment.appBuild = safeBuild(SiloClientIdentity.build)
        environment.osVersion = safeOSVersion("\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)")
        environment.architecture = currentArchitecture()
        return environment
    }

    static func currentArchitecture() -> AstridDiagnosticsArchitecture {
        #if arch(arm64)
        return .arm64
        #elseif arch(x86_64)
        return .x86
        #else
        return .arm64
        #endif
    }

    private static func safeToken(_ raw: String?, in allowed: Set<String>) -> String? {
        guard let raw else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard allowed.contains(value) else { return nil }
        return value.uppercased()
    }

    private static func isNumericVersion(_ value: Substring) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(parts.count) else { return false }
        return parts.allSatisfy { part in
            (1...4).contains(part.count)
                && part.unicodeScalars.allSatisfy { (48...57).contains($0.value) }
        }
    }

    private static func isAllowedVersionChannel(_ value: Substring) -> Bool {
        let parts = value.lowercased().split(separator: ".", omittingEmptySubsequences: false)
        guard let name = parts.first, (1...2).contains(parts.count) else { return false }
        let channels: Set<Substring> = ["alpha", "beta", "rc", "dev", "nightly", "preview", "release"]
        guard channels.contains(name) else { return false }
        if parts.count == 2 {
            let number = parts[1]
            return (1...4).contains(number.count)
                && number.unicodeScalars.allSatisfy { (48...57).contains($0.value) }
        }
        return true
    }
}
