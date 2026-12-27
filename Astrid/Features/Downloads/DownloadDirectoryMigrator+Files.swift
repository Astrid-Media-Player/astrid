//
//  DownloadDirectoryMigrator+Files.swift
//  Astrid
//
//  Low-level file copy, verification and entry helpers for download folder
//  migration.
//

import Darwin
import Foundation

extension DownloadDirectoryMigrator {
    nonisolated static func copyTree(
        from source: URL, to destination: URL, completed: inout Int64, totalBytes: Int64,
        report: @escaping (Int64) async -> Void
    ) async throws {
        let manager = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]
        guard let enumerator = manager.enumerator(
            at: source, includingPropertiesForKeys: keys, options: []
        ) else { throw MigrationError.copyFailed(source.lastPathComponent) }
        let basePath = canonicalPath(source)
        try manager.createDirectory(at: destination, withIntermediateDirectories: true)
        for case let url as URL in enumerator {
            let relative = try relativePath(of: url, under: basePath)
            let target = destination.appendingPathComponent(relative, isDirectory: false)
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isSymbolicLink == true {
                throw MigrationError.copyFailed(relative)
            }
            if values?.isDirectory == true {
                try manager.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            guard values?.isRegularFile == true else { continue }
            try manager.createDirectory(
                at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try await copyFile(
                from: url, to: target, completed: &completed, totalBytes: totalBytes, report: report)
            if let attributes = try? manager.attributesOfItem(atPath: url.path),
               let permissions = attributes[.posixPermissions] {
                try? manager.setAttributes(
                    [.posixPermissions: permissions], ofItemAtPath: target.path)
            }
        }
    }

    nonisolated static func copyFile(
        from source: URL, to destination: URL, completed: inout Int64, totalBytes: Int64,
        report: @escaping (Int64) async -> Void
    ) async throws {
        let manager = FileManager.default
        guard manager.createFile(atPath: destination.path, contents: nil) else {
            throw MigrationError.copyFailed(destination.lastPathComponent)
        }
        do {
            let input = try FileHandle(forReadingFrom: source)
            defer { try? input.close() }
            let output = try FileHandle(forWritingTo: destination)
            defer { try? output.close() }
            while true {
                let chunk = try input.read(upToCount: chunkSize) ?? Data()
                if chunk.isEmpty { break }
                try output.write(contentsOf: chunk)
                completed += Int64(chunk.count)
                await report(completed)
            }
            // The original is deleted after the move, so the copy has to be on
            // the drive rather than in memory by then.
            try output.synchronize()
        } catch {
            throw MigrationError.copyFailed(source.lastPathComponent)
        }
        // A partial file carries the validator its resume depends on. Some
        // volumes cannot store extended attributes; the resume copes without.
        _ = copyfile(source.path, destination.path, nil, copyfile_flags_t(COPYFILE_XATTR))
    }

    nonisolated static func treeBytes(at directory: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]
        ) else { return 0 }
        var bytes: Int64 = 0
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values?.isRegularFile == true else { continue }
            bytes += Int64(max(0, values?.fileSize ?? 0))
        }
        return bytes
    }

    nonisolated static func directoriesMatch(_ left: URL, _ right: URL) -> Bool {
        entries(in: left) == entries(in: right)
    }

    nonisolated static func entries(in directory: URL) -> [String] {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .fileSizeKey],
            options: []
        ) else { return [] }
        let basePath = canonicalPath(directory)
        var result: [String] = []
        for case let url as URL in enumerator {
            guard let relative = try? relativePath(of: url, under: basePath) else { continue }
            let values = try? url.resourceValues(
                forKeys: [.isRegularFileKey, .isDirectoryKey, .fileSizeKey])
            if values?.isDirectory == true {
                result.append("d:\(relative)")
            } else if values?.isRegularFile == true {
                result.append("f:\(relative):\(values?.fileSize ?? 0)")
            }
        }
        return result.sorted()
    }

    nonisolated private static func canonicalPath(_ url: URL) -> String {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        return path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    nonisolated private static func relativePath(of url: URL, under basePath: String) throws -> String {
        let path = canonicalPath(url)
        let prefix = basePath + "/"
        guard path.hasPrefix(prefix) else { throw MigrationError.copyFailed(url.lastPathComponent) }
        return String(path.dropFirst(prefix.count))
    }

    nonisolated static func isValidManagedDirectory(_ url: URL, prefix: String) -> Bool {
        let name = url.lastPathComponent
        guard name.hasPrefix(prefix),
              let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isDirectory == true, values.isSymbolicLink != true else { return false }
        let suffix = String(name.dropFirst(prefix.count))
        return suffix.count == 24 && suffix.allSatisfy(\.isHexDigit)
    }}
