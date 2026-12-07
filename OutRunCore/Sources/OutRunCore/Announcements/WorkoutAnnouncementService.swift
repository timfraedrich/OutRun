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

import AVFoundation
import OSLog
import Perception
import TFSpeechSynthesizer

/// Speaks voice announcements for the events of a ``WorkoutRecorder``.
///
/// Announcements are spoken in the language of the app's current localization, so they match the language of its interface even if the
/// system language differs. They are spoken on the device with the voice of the user preferences, by a speech model that has to be
/// downloaded once with ``modelStore``. Until it is installed ``isVoiceAvailable`` is `false` and nothing is spoken.
///
/// The model is loaded when a recording starts and released once it ended and nothing is spoken anymore, as it takes up about 240 MB of
/// memory. Loading takes about 10 seconds after the app was installed or updated and half a second otherwise; an announcement waits for it.
///
/// While speaking, other audio is ducked and spoken audio, like podcasts, is interrupted. It returns to normal once all queued
/// announcements are spoken. If announcements are restricted to headphones and they are disconnected while speaking, the announcement in
/// progress and all queued ones are stopped, so they do not continue on the speaker.
@Observable
@MainActor
public final class WorkoutAnnouncementService {

    private nonisolated static let logger = Logger(category: "WorkoutAnnouncementService")
    /// Outputs counting as headphones for ``AnnouncementOutput/headphones``. Car audio counts as it is personal to the user like
    /// headphones, AirPlay does not as it typically plays on shared speakers.
    private static let headphonePortTypes: Set<AVAudioSession.Port> = [
        .headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .usbAudio, .carAudio,
    ]
    private nonisolated static let sessionQueue = DispatchQueue(label: "WorkoutAnnouncementService.audioSession")
    /// Longer announcements are spoken sentence by sentence, so the first sentence starts sooner.
    private static let maxChunkCharacters = 80

    /// The store of the speech model announcements are spoken with.
    public let modelStore = SpeechModelStore()
    /// Whether the speech model is being loaded, which an announcement or sample waits for. After the model was installed or the app was
    /// updated this takes about 10 seconds, otherwise about half a second.
    public private(set) var isLoadingVoice = false
    /// The identifier of the voice a sample is being spoken with or waits to be, until it and everything queued with it is spoken.
    public private(set) var sampleVoice: String?
    private let composer = WorkoutAnnouncementComposer()
    private let locale: Locale
    private let language: String
    @ObservationIgnored private var synthesizer: TFSpeechSynthesizer?
    @ObservationIgnored private var synthesizerLoad: Task<TFSpeechSynthesizer?, Never>?
    @ObservationIgnored private var warmUpTask: Task<Void, Never>?
    @ObservationIgnored private var speechEventsTask: Task<Void, Never>?
    @ObservationIgnored private var isRecording = false
    /// The number of callers of ``keepVoiceLoaded()`` currently running.
    @ObservationIgnored private var voiceLoadedRequests = 0
    @ObservationIgnored private weak var recorder: WorkoutRecorder?
    @ObservationIgnored private var userPreferences: UserPreferences?
    @ObservationIgnored private var monitoringTask: Task<Void, Never>?
    @ObservationIgnored private var recordingStatusTask: Task<Void, Never>?
    /// Texts waiting for the speech model to be loaded and the audio session to be activated, with the identifier of the voice to speak
    /// them with, `nil` for the voice of the user preferences.
    @ObservationIgnored private var pendingTexts: [(text: String, voice: String?)] = []
    /// The last of the serially performed audio session operations.
    @ObservationIgnored private var sessionOperation: Task<Void, Never>?
    /// Incremented on every announcement, so a queued deactivation is skipped if an announcement arrived after it was requested.
    @ObservationIgnored private var sessionGeneration = 0
    @ObservationIgnored private var isSessionCategorySet = false
    @ObservationIgnored private var isSessionActive = false
    @ObservationIgnored private var routeChangeObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var mediaServicesResetObserver: (any NSObjectProtocol)?

    /// Whether a sample is being spoken or waits to be, until it and everything queued with it is spoken. See ``sampleVoice``.
    public var isSpeakingSample: Bool {
        sampleVoice != nil
    }

    /// Whether the speech model is installed and speaks the announcement language. Without it nothing is spoken.
    public var isVoiceAvailable: Bool {
        modelStore.state.isInstalled && SupertonicEngine.languages.contains(language)
    }

    init() {
        let locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        self.locale = locale
        self.language = locale.language.languageCode?.identifier ?? "en"
        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let reason = (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
                .flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            MainActor.assumeIsolated { self?.routeDidChange(reason: reason) }
        }
        mediaServicesResetObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isSessionCategorySet = false
                self?.isSessionActive = false
            }
        }
    }

    isolated deinit {
        if let routeChangeObserver { NotificationCenter.default.removeObserver(routeChangeObserver) }
        if let mediaServicesResetObserver { NotificationCenter.default.removeObserver(mediaServicesResetObserver) }
    }

    /// Announces the events of the recorder according to the user preferences until ``stopMonitoring()`` is called.
    /// - note: Monitoring a different recorder stops monitoring the previous one. The events of a recorder can only be consumed once, so
    /// monitoring it again after it was stopped announces nothing.
    func startMonitoring(_ recorder: WorkoutRecorder, userPreferences: UserPreferences) {
        monitoringTask?.cancel()
        recordingStatusTask?.cancel()
        self.recorder = recorder
        self.userPreferences = userPreferences
        let events = recorder.events
        monitoringTask = Task {
            for await event in events {
                announce(event)
            }
        }
        let isRecording = Perceptions { [weak recorder] in recorder?.status.isCollectingData ?? false }
        recordingStatusTask = Task {
            for await isRecording in isRecording {
                recordingDidChange(isRecording: isRecording)
            }
        }
    }

    /// - note: Announcements already queued are still spoken.
    func stopMonitoring() {
        monitoringTask?.cancel()
        monitoringTask = nil
        recordingStatusTask?.cancel()
        recordingStatusTask = nil
        recorder = nil
        userPreferences = nil
        recordingDidChange(isRecording: false)
    }

    /// Speaks an example announcement in the units of the user preferences and for the type of the recorded workout, `running` if no
    /// recorder is monitored.
    /// - parameter voice: The identifier of the voice to speak with, one of ``SpeechModelStore/voiceIdentifiers``, `nil` for the voice of
    /// the user preferences.
    /// - note: The sample is spoken even if announcements are disabled or no headphones are connected, so users can preview it. It is not
    /// spoken if no voice is available or while ``isSpeakingSample`` is `true`.
    public func speakSample(voice: String? = nil) {
        guard isVoiceAvailable, !isSpeakingSample else { return }
        let preferences = userPreferences ?? UserPreferences(preferences: [:])
        let voice = voice ?? preferences.announcementVoice
        sampleVoice = voice
        speak(composer.sampleText(
            workoutType: recorder?.workoutType ?? .running,
            distanceUnit: preferences.safeDistanceUnit(),
            speedUnit: preferences.safeSpeedUnit(),
            locale: locale
        ), voice: voice)
    }

    /// Stops the sample, if ``isSpeakingSample`` is `true`, and everything queued with it.
    public func stopSample() {
        guard isSpeakingSample else { return }
        pendingTexts.removeAll()
        sampleVoice = nil
        synthesizer?.stopSpeaking()
        deactivateSession()
        releaseSynthesizerIfUnused()
    }

    /// Loads the speech model once it is installed and keeps it loaded until the calling task is cancelled, so a sample starts right away.
    /// While it loads, ``isLoadingVoice`` is `true`.
    public func keepVoiceLoaded() async {
        voiceLoadedRequests += 1
        defer {
            voiceLoadedRequests -= 1
            releaseSynthesizerIfUnused()
        }
        let isInstalled = Perceptions { [modelStore] in modelStore.state.isInstalled }
        for await isInstalled in isInstalled where isInstalled && isVoiceAvailable {
            await loadSynthesizer()
        }
    }

    /// Stops speaking, releases the speech model and deletes it from the device.
    public func deleteVoice() async {
        pendingTexts.removeAll()
        sampleVoice = nil
        synthesizer?.stopSpeaking()
        deactivateSession()
        _ = await synthesizerLoad?.value
        releaseSynthesizer()
        await modelStore.delete()
    }

    private func announce(_ event: WorkoutRecorderEvent) {
        guard let recorder, let userPreferences, userPreferences.announcementsEnabled else { return }
        guard isVoiceAvailable else {
            Self.logger.debug("Skipped announcement as the speech model is not installed.")
            return
        }
        guard userPreferences.announcementOutput == .anyOutput || Self.isHeadphoneRouteActive() else {
            Self.logger.debug("Skipped announcement as no headphones are connected.")
            return
        }
        speak(composer.text(
            for: event,
            workoutType: recorder.workoutType,
            distanceUnit: userPreferences.safeDistanceUnit(),
            speedUnit: userPreferences.safeSpeedUnit(),
            locale: locale
        ))
    }

    /// - parameter voice: The identifier of the voice to speak with, `nil` for the voice of the user preferences.
    private func speak(_ text: String, voice: String? = nil) {
        pendingTexts.append((text, voice))
        sessionGeneration += 1
        performSessionOperation { [self] in
            guard !pendingTexts.isEmpty else { return }
            guard let synthesizer = await loadSynthesizer() else {
                pendingTexts.removeAll()
                sampleVoice = nil
                return
            }
            guard !pendingTexts.isEmpty else { return }
            await activateSession()
            let preferredVoice = userPreferences?.announcementVoice ?? SpeechModelStore.defaultVoiceIdentifier
            for (text, voiceIdentifier) in pendingTexts {
                let voiceIdentifier = voiceIdentifier ?? preferredVoice
                let voice = synthesizer.engine.voices.first { $0.id == voiceIdentifier }
                synthesizer.speak(SpeechUtterance(text, language: language, voice: voice))
            }
            pendingTexts.removeAll()
        }
    }

    private func recordingDidChange(isRecording: Bool) {
        guard isRecording != self.isRecording else { return }
        self.isRecording = isRecording
        if isRecording {
            guard userPreferences?.announcementsEnabled == true, isVoiceAvailable else { return }
            Task { await loadSynthesizer() }
        } else {
            releaseSynthesizerIfUnused()
        }
    }

    /// Loads the speech model, unless it is loaded or being loaded already, and warms it up afterwards.
    /// - returns: The synthesizer, `nil` if the model is not installed or failed to load.
    @discardableResult
    private func loadSynthesizer() async -> TFSpeechSynthesizer? {
        if let synthesizer { return synthesizer }
        if let synthesizerLoad { return await synthesizerLoad.value }
        guard let modelDirectory = modelStore.modelDirectory else { return nil }
        isLoadingVoice = true
        let load = Task { () -> TFSpeechSynthesizer? in
            defer {
                synthesizerLoad = nil
                isLoadingVoice = false
            }
            let engine: SupertonicEngine
            do {
                let loadStart = ContinuousClock.now
                engine = try await SupertonicEngine.load(
                    modelDirectory: modelDirectory,
                    defaultOptions: .init(maxChunkCharacters: Self.maxChunkCharacters)
                )
                let duration = ContinuousClock.now - loadStart
                Self.logger.info("Loaded the speech model in \(duration.description, privacy: .public).")
            } catch {
                Self.logger.error("Failed to load the speech model: \((error as CustomDebugStringConvertible).debugDescription).")
                return nil
            }
            guard modelStore.state.isInstalled else {
                Self.logger.info("Discarded the loaded speech model as it was deleted meanwhile.")
                return nil
            }
            install(TFSpeechSynthesizer(engine: engine))
            return synthesizer
        }
        synthesizerLoad = load
        return await load.value
    }

    /// Stores the synthesizer, observes its events and warms its model up, then releases it again if nothing uses it.
    /// - note: Runs within the load task, so every caller awaiting the load gets a synthesizer that is stored and observed already.
    private func install(_ synthesizer: TFSpeechSynthesizer) {
        self.synthesizer = synthesizer
        observeSpeechEvents(of: synthesizer)
        let engine = synthesizer.engine
        warmUpTask = Task {
            do {
                try await engine.warmUp()
            } catch is CancellationError {
                return
            } catch {
                Self.logger.error("Failed to warm up the speech model: \((error as CustomDebugStringConvertible).debugDescription).")
            }
        }
        releaseSynthesizerIfUnused()
    }

    private func observeSpeechEvents(of synthesizer: TFSpeechSynthesizer) {
        let events = synthesizer.events()
        speechEventsTask = Task { [weak self] in
            for await event in events {
                switch event {
                case .finished, .cancelled:
                    self?.speechDidEnd()
                case .failed(_, let error):
                    Self.logger.error("Failed to speak an announcement: \((error as CustomDebugStringConvertible).debugDescription).")
                    self?.speechDidEnd()
                case .started, .paused, .continued:
                    break
                }
            }
        }
    }

    private func speechDidEnd() {
        guard synthesizer?.isSpeaking != true, pendingTexts.isEmpty else { return }
        sampleVoice = nil
        deactivateSession()
        releaseSynthesizerIfUnused()
    }

    /// Releases the speech model unless a recording is in progress or something is or will be spoken.
    private func releaseSynthesizerIfUnused() {
        guard !isRecording, voiceLoadedRequests == 0, pendingTexts.isEmpty, synthesizer?.isSpeaking != true else { return }
        releaseSynthesizer()
    }

    private func releaseSynthesizer() {
        guard synthesizer != nil else { return }
        warmUpTask?.cancel()
        warmUpTask = nil
        speechEventsTask?.cancel()
        speechEventsTask = nil
        synthesizer = nil
        Self.logger.info("Released the speech model.")
    }

    private func routeDidChange(reason: AVAudioSession.RouteChangeReason?) {
        guard reason == .oldDeviceUnavailable, synthesizer?.isSpeaking == true || !pendingTexts.isEmpty,
              userPreferences?.announcementOutput ?? .headphones == .headphones, !Self.isHeadphoneRouteActive()
        else { return }
        Self.logger.info("Stopped announcements as the headphones were disconnected.")
        pendingTexts.removeAll()
        sampleVoice = nil
        synthesizer?.stopSpeaking()
        deactivateSession()
    }

    /// Performs the operation once all previously requested ones have completed.
    private func performSessionOperation(_ operation: @escaping @MainActor () async -> Void) {
        let previousOperation = sessionOperation
        sessionOperation = Task {
            await previousOperation?.value
            await operation()
        }
    }

    private func activateSession() async {
        guard !isSessionActive else { return }
        do {
            if !isSessionCategorySet {
                try await Self.performOnSessionQueue { session in
                    try session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
                }
                isSessionCategorySet = true
            }
            if #available(iOS 27.0, *) {
                isSessionActive = try await AVAudioSession.sharedInstance().activate(options: [])
            } else {
                try await Self.performOnSessionQueue { session in try session.setActive(true) }
                isSessionActive = true
            }
            if !isSessionActive { Self.logger.error("Failed to activate audio session.") }
        } catch {
            Self.logger.error("Failed to activate audio session: \((error as CustomDebugStringConvertible).debugDescription).")
        }
    }

    private func deactivateSession() {
        let generation = sessionGeneration
        performSessionOperation { [self] in
            guard generation == sessionGeneration, isSessionActive else { return }
            isSessionActive = false
            do {
                if #available(iOS 27.0, *) {
                    _ = try await AVAudioSession.sharedInstance().deactivate(options: .notifyOthersOnDeactivation)
                } else {
                    try await Self.performOnSessionQueue { session in
                        try session.setActive(false, options: .notifyOthersOnDeactivation)
                    }
                }
            } catch {
                Self.logger.error("Failed to deactivate audio session: \((error as CustomDebugStringConvertible).debugDescription).")
            }
        }
    }

    /// Performs the blocking audio session operation off the main thread.
    private nonisolated static func performOnSessionQueue(_ operation: @escaping @Sendable (AVAudioSession) throws -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            sessionQueue.async {
                do {
                    try operation(.sharedInstance())
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func isHeadphoneRouteActive() -> Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { headphonePortTypes.contains($0.portType) }
    }
}
