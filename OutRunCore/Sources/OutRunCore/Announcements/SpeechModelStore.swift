//
// OutRun
// Copyright (C) 2026 Tim Fraedrich
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program. If not, see https://www.gnu.org/licenses/.
//

import CryptoKit
import Foundation
import OSLog
import Perception
import Synchronization
import ZIPFoundation

/// Downloads and stores the speech model voice announcements are spoken with.
///
/// The model is downloaded from the TFSpeechSynthesizer release it was published with, checked against its SHA-256 checksum and
/// installed in the application support directory, excluded from backups. Models of other versions found there are removed.
@Observable
@MainActor
public final class SpeechModelStore {

    /// The identifiers of the voices of the model, ``defaultVoiceIdentifier`` among them.
    public nonisolated static let voiceIdentifiers = ["F1", "F2", "F3", "F4", "F5", "M1", "M2", "M3", "M4", "M5"]
    public nonisolated static let defaultVoiceIdentifier = "F1"

    private nonisolated static let logger = Logger(category: "SpeechModelStore")
    private nonisolated static let downloadURL = URL(
        string: "https://github.com/timfraedrich/TFSpeechSynthesizer/releases/download/v1.0.0/supertonic3-coreml-int8.zip"
    )!
    private nonisolated static let checksum = "7c7a5a5306b82b122aa5cc9b2c63df73072b2d64c8ea849a55aed82199ac628e"
    /// The name of the model directory in the archive.
    private nonisolated static let archivedModelName = "supertonic3-coreml-int8"
    private nonisolated static let storeDirectory = URL.applicationSupportDirectory.appending(
        path: "SpeechModels",
        directoryHint: .isDirectory
    )
    /// Named after the version of the model, so a different one is removed as outdated.
    private nonisolated static let installedModelDirectory = storeDirectory.appending(
        path: "supertonic3-coreml-int8-v1.0.0",
        directoryHint: .isDirectory
    )

    /// The rough size of the download in bytes.
    public let approximateDownloadSize: Int64 = 90_000_000
    /// The rough storage space the installed model takes up in bytes.
    public let approximateInstalledSize: Int64 = 130_000_000
    public private(set) var state: State
    @ObservationIgnored private var downloadTask: Task<Void, Never>?

    /// The directory of the installed model, `nil` if it is not installed.
    var modelDirectory: URL? { state.isInstalled ? Self.installedModelDirectory : nil }

    init() {
        let manifest = Self.installedModelDirectory.appending(path: "manifest.json")
        state = FileManager.default.fileExists(atPath: manifest.path(percentEncoded: false)) ? .installed : .notInstalled
        Task { await Self.removeOutdatedModels() }
    }

    /// Downloads and installs the model, unless it is installed or already being downloaded.
    /// - warning: The user has to accept the license of the model first, see ``UserPreferences/voiceModelLicenseAcceptanceDate``.
    public func download() {
        guard downloadTask == nil, !state.isInstalled else { return }
        state = .downloading(progress: 0)
        downloadTask = Task {
            do {
                let archive = try await Self.downloadArchive { progress in
                    Task { @MainActor in self.downloadDidProgress(progress) }
                }
                state = .installing
                try await Self.install(archive)
                state = .installed
                Self.logger.info("Installed the speech model.")
            } catch {
                if Task.isCancelled {
                    state = .notInstalled
                } else {
                    Self.logger.error("Failed to install the speech model: \((error as CustomDebugStringConvertible).debugDescription).")
                    state = .failed(error)
                }
            }
            downloadTask = nil
        }
    }

    /// - note: Once the download completed, the model is installed regardless.
    public func cancelDownload() {
        downloadTask?.cancel()
    }

    /// - warning: The model must not be in use, as its files are removed.
    func delete() async {
        guard state.isInstalled else { return }
        state = .notInstalled
        do {
            try await Self.removeItem(at: Self.installedModelDirectory)
        } catch {
            Self.logger.error("Failed to delete the speech model: \((error as CustomDebugStringConvertible).debugDescription).")
        }
    }

    private func downloadDidProgress(_ progress: Double) {
        guard case .downloading = state else { return }
        state = .downloading(progress: progress)
    }

    /// - returns: The location of the downloaded archive in the temporary directory.
    @concurrent
    private nonisolated static func downloadArchive(onProgress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let delegate = DownloadProgressDelegate(onProgress: onProgress)
        let (location, response) = try await URLSession.shared.download(from: downloadURL, delegate: delegate)
        let archive = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).zip")
        try FileManager.default.moveItem(at: location, to: archive)
        let statusCode = (response as? HTTPURLResponse)?.statusCode
        guard statusCode == 200 else {
            try? FileManager.default.removeItem(at: archive)
            throw InstallationError.unexpectedResponse(statusCode: statusCode)
        }
        return archive
    }

    /// Checks, extracts and installs the archive, replacing an installed model, and removes the archive.
    @concurrent
    private nonisolated static func install(_ archive: URL) async throws {
        let fileManager = FileManager.default
        defer { try? fileManager.removeItem(at: archive) }
        guard try sha256(of: archive) == checksum else { throw InstallationError.checksumMismatch }
        let extractionDirectory = fileManager.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? fileManager.removeItem(at: extractionDirectory) }
        try fileManager.createDirectory(at: extractionDirectory, withIntermediateDirectories: true)
        try fileManager.unzipItem(at: archive, to: extractionDirectory)
        let model = extractionDirectory.appending(path: archivedModelName, directoryHint: .isDirectory)
        guard fileManager.fileExists(atPath: model.appending(path: "manifest.json").path(percentEncoded: false)) else {
            throw InstallationError.modelMissing
        }
        var storeDirectory = storeDirectory
        try fileManager.createDirectory(at: storeDirectory, withIntermediateDirectories: true)
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try storeDirectory.setResourceValues(resourceValues)
        if fileManager.fileExists(atPath: installedModelDirectory.path(percentEncoded: false)) {
            try fileManager.removeItem(at: installedModelDirectory)
        }
        try fileManager.moveItem(at: model, to: installedModelDirectory)
    }

    private nonisolated static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1 << 20), !data.isEmpty {
            hash.update(data: data)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    @concurrent
    private nonisolated static func removeOutdatedModels() async {
        let contents = (try? FileManager.default.contentsOfDirectory(at: storeDirectory, includingPropertiesForKeys: nil)) ?? []
        for url in contents where url.lastPathComponent != installedModelDirectory.lastPathComponent {
            do {
                try FileManager.default.removeItem(at: url)
                logger.info("Removed the outdated speech model \(url.lastPathComponent, privacy: .public).")
            } catch {
                logger.error("Failed to remove an outdated speech model: \((error as CustomDebugStringConvertible).debugDescription).")
            }
        }
    }

    @concurrent
    private nonisolated static func removeItem(at url: URL) async throws {
        try FileManager.default.removeItem(at: url)
    }
}

extension SpeechModelStore {

    /// Reports the progress of a download in steps of at least one percent.
    private final class DownloadProgressDelegate: NSObject, URLSessionTaskDelegate, Sendable {

        private let onProgress: @Sendable (Double) -> Void
        private let observation = Mutex<NSKeyValueObservation?>(nil)
        private let reportedPercent = Mutex(-1)

        init(onProgress: @escaping @Sendable (Double) -> Void) {
            self.onProgress = onProgress
        }

        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            let observation = task.progress.observe(\.fractionCompleted) { [weak self] progress, _ in
                self?.report(progress.fractionCompleted)
            }
            self.observation.withLock { $0 = observation }
        }

        private func report(_ progress: Double) {
            let percent = Int(progress * 100)
            let isNewPercent = reportedPercent.withLock { reportedPercent in
                guard percent > reportedPercent else { return false }
                reportedPercent = percent
                return true
            }
            if isNewPercent { onProgress(progress) }
        }
    }
}
