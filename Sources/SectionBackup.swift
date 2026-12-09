//
//  SectionBackup.swift
//
//  Read-only pre-flight discovery of OneNote native section backups.
//

import Foundation

/// Pre-flight helper for OneNote local native section files.
///
/// `sections(in:)` walks a directory the caller has explicitly chosen, collects
/// regular `*.one` files, and keeps only those whose leading bytes carry the
/// MS-ONESTORE file type GUID `{7B5C52E4-D88C-4DA7-AEB1-5378D02996D3}` and
/// whose size is at least 1024 bytes.
///
/// This is deliberately a shallow structural pre-check, not document
/// validation: it does not parse the OneStore container, does not look at
/// pages or revisions, and never claims that a candidate is restorable. Files
/// that fail the check are skipped silently.
///
/// The helper performs no writes, extracts no archives, writes no restored
/// data, and never goes looking for OneNote cache databases or sign-in state
/// on its own. Only the directory tree supplied by the caller is read.
enum SectionBackup {

    /// Reasons the scan cannot start or cannot continue.
    enum Failure: Error, CustomStringConvertible {
        /// The supplied root URL is not a `file://` URL.
        case rootIsNotFileURL(URL)
        /// The supplied root is itself a symbolic link.
        case rootIsSymbolicLink(URL)
        /// The supplied root exists but is not a directory.
        case rootIsNotDirectory(URL)
        /// The supplied root lives on a non-local volume.
        case rootIsNotLocalVolume(URL)
        /// The root could not be inspected at all (for example, it is missing).
        case cannotInspectRoot(URL, Error)
        /// A directory inside the tree could not be listed.
        case cannotListDirectory(URL, Error)

        var description: String {
            switch self {
            case .rootIsNotFileURL(let url):
                return "SectionBackup: root is not a file URL: \(url.absoluteString)"
            case .rootIsSymbolicLink(let url):
                return "SectionBackup: root is a symbolic link: \(url.path)"
            case .rootIsNotDirectory(let url):
                return "SectionBackup: root is not a directory: \(url.path)"
            case .rootIsNotLocalVolume(let url):
                return "SectionBackup: root is not on a local volume: \(url.path)"
            case .cannotInspectRoot(let url, let error):
                return "SectionBackup: cannot inspect root \(url.path): \(error)"
            case .cannotListDirectory(let url, let error):
                return "SectionBackup: cannot list directory \(url.path): \(error)"
            }
        }
    }

    /// `{7B5C52E4-D88C-4DA7-AEB1-5378D02996D3}` as laid out by MS-ONESTORE:
    /// the first three GUID components are little-endian, the fourth is stored
    /// verbatim.
    private static let oneStoreFileTypeGUID: [UInt8] = [
        0xE4, 0x52, 0x5C, 0x7B,   // 7B5C52E4
        0x8C, 0xD8,               // D88C
        0xA7, 0x4D,               // 4DA7
        0xAE, 0xB1, 0x53, 0x78,   // AEB1
        0xD0, 0x29, 0x96, 0xD3    // 5378D02996D3
    ]

    /// Smallest plausible section file for this pre-check.
    private static let minimumFileSize = 1024

    /// Recursively finds `.one` files under `root` that pass the pre-check.
    ///
    /// Symbolic links (files or directories), Finder aliases and hidden items
    /// are skipped and never traversed. The result contains only valid
    /// candidates, sorted by path; everything else is omitted.
    ///
    /// - Parameter root: An explicitly selected local directory.
    /// - Returns: Valid candidates sorted by path.
    /// - Throws: ``SectionBackup/Failure`` when `root` itself is unusable or a
    ///   subdirectory cannot be listed.
    static func sections(in root: URL) throws -> [URL] {
        try validate(root: root)

        var candidates: [URL] = []
        try collectSections(in: root, into: &candidates)
        return candidates.sorted { $0.path < $1.path }
    }

    // MARK: - Root validation

    private static func validate(root: URL) throws {
        guard root.isFileURL else {
            throw Failure.rootIsNotFileURL(root)
        }

        let keys: Set<URLResourceKey> = [
            .isSymbolicLinkKey,
            .isDirectoryKey,
            .volumeIsLocalKey
        ]

        let values: URLResourceValues
        do {
            values = try root.resourceValues(forKeys: keys)
        } catch {
            throw Failure.cannotInspectRoot(root, error)
        }

        if values.isSymbolicLink == true {
            throw Failure.rootIsSymbolicLink(root)
        }
        guard values.isDirectory == true else {
            throw Failure.rootIsNotDirectory(root)
        }
        if values.volumeIsLocal == false {
            throw Failure.rootIsNotLocalVolume(root)
        }
    }

    // MARK: - Recursion

    private static func collectSections(in directory: URL, into results: inout [URL]) throws {
        var keys: Set<URLResourceKey> = [
            .isSymbolicLinkKey,
            .isDirectoryKey,
            .isRegularFileKey,
            .isHiddenKey,
            .fileSizeKey
        ]
        #if os(macOS)
        keys.insert(.isAliasFileKey)
        #endif

        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles]
            )
        } catch {
            throw Failure.cannotListDirectory(directory, error)
        }

        for entry in entries {
            guard let values = try? entry.resourceValues(forKeys: keys) else {
                continue
            }

            // Never traverse links of any kind, and never surface hidden items.
            if values.isSymbolicLink == true { continue }
            if values.isHidden == true { continue }
            #if os(macOS)
            if values.isAliasFile == true { continue }
            #endif

            if values.isDirectory == true {
                try collectSections(in: entry, into: &results)
                continue
            }

            guard values.isRegularFile == true,
                  entry.pathExtension.lowercased() == "one",
                  let size = values.fileSize,
                  size >= minimumFileSize,
                  hasOneStoreFileTypeGUID(at: entry)
            else {
                continue
            }

            results.append(entry)
        }
    }

    // MARK: - Header pre-check

    /// Reads the first 16 bytes only and compares them with the OneStore file
    /// type GUID. Unreadable or shorter files simply fail the check.
    private static func hasOneStoreFileTypeGUID(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return false
        }
        defer { try? handle.close() }

        guard let data = try? handle.read(upToCount: oneStoreFileTypeGUID.count),
              data.count == oneStoreFileTypeGUID.count
        else {
            return false
        }

        return data.elementsEqual(oneStoreFileTypeGUID)
    }
}
