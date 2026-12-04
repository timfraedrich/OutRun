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

/// Speaks voice announcements for the events of a ``WorkoutRecorder``.
///
/// Announcements are spoken in the language of the app's current localization, so they match the language of its interface even if the
/// system language differs. The voice is the installed voice of that language with the region of the user's preferred languages of that
/// language, otherwise of the localization, of the system's speech language or of the language's likely region, otherwise of any region.
/// Only enhanced and premium voices are used, premium ones before enhanced ones within a region. Compact voices and novelty and personal
/// voices are not, so if no suitable voice is installed ``isVoiceAvailable`` is `false` and nothing is spoken. The installed voices are
/// looked up off the main thread, as the lookup can block for minutes while voices are downloaded or deleted, so ``isVoiceAvailable`` is
/// `nil` until the first lookup completes. The voice is chosen again shortly after the installed voices change.
///
/// While speaking, other audio is ducked and spoken audio, like podcasts, is interrupted. It returns to normal once all queued
/// announcements are spoken. If announcements are restricted to headphones and they are disconnected while speaking, the announcement in
/// progress and all queued ones are stopped, so they do not continue on the speaker.
@Observable
@MainActor
public final class WorkoutAnnouncementService {

    private nonisolated static let logger = Logger(category: "WorkoutAnnouncementService")
    /// Outputs counting as headphones for ``AnnouncementOutput/headphones``. Car audio counts as it is personal to the user like headphones,
    /// AirPlay does not as it typically plays on shared speakers.
    private static let headphonePortTypes: Set<AVAudioSession.Port> = [
        .headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .usbAudio, .carAudio,
    ]
    private nonisolated static let sessionQueue = DispatchQueue(label: "WorkoutAnnouncementService.audioSession")
    private nonisolated static let voiceQueue = DispatchQueue(label: "WorkoutAnnouncementService.voices")
    /// How long the installed voices have to stay unchanged before they are looked up again, as they change in bursts.
    private static let voiceLookupDelay: Duration = .seconds(1)
    private static let voiceLookupTimeout: Duration = .seconds(10)

    private let composer = WorkoutAnnouncementComposer()
    private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private var speechDelegate: SpeechDelegate?
    private let locale: Locale
    private var voice: AVSpeechSynthesisVoice?
    private var hasLookedUpVoice = false
    @ObservationIgnored private var isLookingUpVoice = false
    /// Whether the installed voices changed during the lookup in progress, so they are looked up again afterwards.
    @ObservationIgnored private var isVoiceLookupRequested = false
    @ObservationIgnored private var scheduledVoiceLookup: Task<Void, Never>?
    @ObservationIgnored private var isWarmUpDeferred = false
    @ObservationIgnored private weak var recorder: WorkoutRecorder?
    @ObservationIgnored private var userPreferences: UserPreferences?
    @ObservationIgnored private var monitoringTask: Task<Void, Never>?
    /// Retained so its identifier cannot be reused by a later utterance while it is compared against.
    @ObservationIgnored private var lastUtterance: AVSpeechUtterance?
    /// Utterances waiting for the audio session to be activated.
    @ObservationIgnored private var pendingUtterances: [AVSpeechUtterance] = []
    /// The last of the serially performed audio session operations.
    @ObservationIgnored private var sessionOperation: Task<Void, Never>?
    /// Incremented on every announcement, so a queued deactivation is skipped if an announcement arrived after it was requested.
    @ObservationIgnored private var sessionGeneration = 0
    @ObservationIgnored private var isSessionCategorySet = false
    @ObservationIgnored private var isSessionActive = false
    @ObservationIgnored private var routeChangeObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var voicesChangeObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var mediaServicesResetObserver: (any NSObjectProtocol)?

    /// Whether an enhanced or premium voice for the announcement language is installed, `nil` until the installed voices were looked up
    /// for the first time. Without one nothing is spoken.
    public var isVoiceAvailable: Bool? { hasLookedUpVoice ? voice != nil : nil }

    /// The name of the announcement language in that language, for example "English" or "Deutsch".
    public var voiceLanguageName: String {
        locale.language.languageCode.flatMap { locale.localizedString(forLanguageCode: $0.identifier) } ?? locale.identifier
    }

    init() {
        let locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        self.locale = locale
        let speechDelegate = SpeechDelegate { [weak self] utterance in self?.speechDidEnd(utterance) }
        synthesizer.delegate = speechDelegate
        self.speechDelegate = speechDelegate
        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let reason = (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
                .flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            MainActor.assumeIsolated { self?.routeDidChange(reason: reason) }
        }
        voicesChangeObserver = NotificationCenter.default.addObserver(
            forName: AVSpeechSynthesizer.availableVoicesDidChangeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            let thread = Thread.isMainThread ? "main thread" : Thread.current.description
            let timestamp = Date.now.formatted(.iso8601.time(includingFractionalSeconds: true))
            Self.logger.debug("Installed voices changed, notified on \(thread, privacy: .public) at \(timestamp, privacy: .public).")
            Task { @MainActor [weak self] in self?.installedVoicesDidChange() }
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
        lookUpVoice()
    }

    isolated deinit {
        if let routeChangeObserver { NotificationCenter.default.removeObserver(routeChangeObserver) }
        if let voicesChangeObserver { NotificationCenter.default.removeObserver(voicesChangeObserver) }
        if let mediaServicesResetObserver { NotificationCenter.default.removeObserver(mediaServicesResetObserver) }
    }

    /// Announces the events of the recorder according to the user preferences until ``stopMonitoring()`` is called.
    /// - note: Monitoring a different recorder stops monitoring the previous one. The events of a recorder can only be consumed once, so
    /// monitoring it again after it was stopped announces nothing.
    func startMonitoring(_ recorder: WorkoutRecorder, userPreferences: UserPreferences) {
        monitoringTask?.cancel()
        self.recorder = recorder
        self.userPreferences = userPreferences
        let events = recorder.events
        warmUpSynthesizer()
        monitoringTask = Task {
            for await event in events {
                announce(event)
            }
        }
    }

    /// - note: Announcements already queued are still spoken.
    func stopMonitoring() {
        monitoringTask?.cancel()
        monitoringTask = nil
        recorder = nil
        userPreferences = nil
    }

    /// Speaks an example announcement in the units of the user and for the type of the recorded workout, `running` if no recorder is
    /// monitored.
    /// - note: The sample is spoken even if announcements are disabled or no headphones are connected, so users can preview it. It is not
    /// spoken if no voice is available.
    public func speakSample() {
        guard let voice else { return }
        let preferences = userPreferences ?? UserPreferences(preferences: [:])
        speak(composer.sampleText(
            workoutType: recorder?.workoutType ?? .running,
            distanceUnit: preferences.safeDistanceUnit(),
            speedUnit: preferences.safeSpeedUnit(),
            locale: locale
        ), voice: voice)
    }

    private func announce(_ event: WorkoutRecorderEvent) {
        guard let recorder, let userPreferences, userPreferences.announcementsEnabled else { return }
        guard let voice else {
            Self.logger.debug("Skipped announcement as no enhanced or premium voice is installed.")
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
        ), voice: voice)
    }

    private func speak(_ text: String, voice: AVSpeechSynthesisVoice) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        lastUtterance = utterance
        pendingUtterances.append(utterance)
        sessionGeneration += 1
        performSessionOperation { [self] in
            await activateSession()
            for utterance in pendingUtterances {
                synthesizer.speak(utterance)
            }
            pendingUtterances.removeAll()
        }
    }

    /// Synthesizes a short utterance without output, so the voice is loaded before the first announcement.
    /// - note: While the voice is looked up, warming up is deferred until the lookup completes.
    private func warmUpSynthesizer() {
        guard scheduledVoiceLookup == nil, !isLookingUpVoice else {
            isWarmUpDeferred = true
            return
        }
        isWarmUpDeferred = false
        guard let voice else { return }
        let utterance = AVSpeechUtterance(string: "1")
        utterance.voice = voice
        synthesizer.write(utterance) { @Sendable _ in }
    }

    private func installedVoicesDidChange() {
        guard !isLookingUpVoice else {
            isVoiceLookupRequested = true
            return
        }
        scheduleVoiceLookup()
    }

    private func scheduleVoiceLookup() {
        scheduledVoiceLookup?.cancel()
        scheduledVoiceLookup = Task {
            do {
                try await Task.sleep(for: Self.voiceLookupDelay)
            } catch {
                return
            }
            scheduledVoiceLookup = nil
            lookUpVoice()
        }
    }

    /// Looks up the voice on the voice queue. If that takes longer than the timeout, the previous voice is kept until it completes.
    private func lookUpVoice() {
        isLookingUpVoice = true
        let locale = locale
        let timeout = Task {
            do {
                try await Task.sleep(for: Self.voiceLookupTimeout)
            } catch {
                return
            }
            let timeout = Self.voiceLookupTimeout.description
            Self.logger.error("Installed voices were not looked up within \(timeout, privacy: .public), keeping the previous voice.")
        }
        Task {
            let voice = await withCheckedContinuation { (continuation: CheckedContinuation<AVSpeechSynthesisVoice?, Never>) in
                Self.voiceQueue.async { continuation.resume(returning: Self.voice(for: locale)) }
            }
            timeout.cancel()
            didLookUpVoice(voice)
        }
    }

    private func didLookUpVoice(_ newVoice: AVSpeechSynthesisVoice?) {
        let isVoiceChanged = newVoice?.identifier != voice?.identifier
        if isVoiceChanged {
            voice = newVoice
            if let newVoice {
                pendingUtterances.forEach { $0.voice = newVoice }
            }
        }
        if !hasLookedUpVoice {
            hasLookedUpVoice = true
        }
        isLookingUpVoice = false
        if isVoiceLookupRequested {
            isVoiceLookupRequested = false
            scheduleVoiceLookup()
        }
        if monitoringTask != nil, isVoiceChanged || isWarmUpDeferred {
            warmUpSynthesizer()
        }
    }

    private func routeDidChange(reason: AVAudioSession.RouteChangeReason?) {
        guard reason == .oldDeviceUnavailable, lastUtterance != nil,
              userPreferences?.announcementOutput ?? .headphones == .headphones, !Self.isHeadphoneRouteActive()
        else { return }
        Self.logger.info("Stopped announcements as the headphones were disconnected.")
        pendingUtterances.removeAll()
        synthesizer.stopSpeaking(at: .immediate)
        lastUtterance = nil
        deactivateSession()
    }

    private func speechDidEnd(_ utterance: ObjectIdentifier) {
        guard let lastUtterance, utterance == ObjectIdentifier(lastUtterance) else { return }
        self.lastUtterance = nil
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

    /// - warning: Blocks until the speech service responds, which can take minutes while voices are downloaded or deleted.
    private nonisolated static func voice(for locale: Locale) -> AVSpeechSynthesisVoice? {
        let systemLanguage = AVSpeechSynthesisVoice.currentLanguageCode()
        let isSystemLanguage = Locale(identifier: systemLanguage).language.languageCode == locale.language.languageCode
        let voice = bestVoice(for: locale, systemLanguage: isSystemLanguage ? systemLanguage : nil)
        if voice == nil {
            logger.notice("No enhanced or premium voice installed for the announcement language.")
        }
        return voice
    }

    private nonisolated static func bestVoice(for locale: Locale, systemLanguage: String?) -> AVSpeechSynthesisVoice? {
        guard let languageCode = locale.language.languageCode else { return nil }
        let preferredLanguageRegions = Locale.preferredLanguages
            .map(Locale.Language.init(identifier:))
            .filter { $0.languageCode == languageCode }
            .compactMap(\.region)
        let regionCandidates = preferredLanguageRegions + [
            locale.language.region,
            systemLanguage.flatMap { Locale.Language(identifier: $0).region },
            Locale.Language(identifier: locale.language.maximalIdentifier).region,
        ].compactMap { $0 }
        let preferredRegions = regionCandidates.reduce(into: [Locale.Region]()) { if !$0.contains($1) { $0.append($1) } }
        func rank(_ voice: AVSpeechSynthesisVoice) -> (Int, Int) {
            let region = Locale.Language(identifier: voice.language).region
            let regionRank = region.flatMap(preferredRegions.firstIndex(of:)) ?? preferredRegions.count
            let qualityRank = voice.quality == .premium ? 0 : 1
            return (regionRank, qualityRank)
        }
        let lookupStart = ContinuousClock.now
        let voices = AVSpeechSynthesisVoice.speechVoices()
        let lookupDuration = ContinuousClock.now - lookupStart
        logger.debug("Looked up \(voices.count) installed voices in \(lookupDuration.description, privacy: .public).")
        return voices
            .filter { voice in
                Locale.Language(identifier: voice.language).languageCode == languageCode
                    && [.enhanced, .premium].contains(voice.quality)
                    && voice.voiceTraits.isDisjoint(with: [.isNoveltyVoice, .isPersonalVoice])
            }
            .min { rank($0) < rank($1) }
    }
}

extension WorkoutAnnouncementService {

    private final class SpeechDelegate: NSObject, AVSpeechSynthesizerDelegate, Sendable {

        private let onEnd: @MainActor @Sendable (ObjectIdentifier) -> Void

        init(onEnd: @escaping @MainActor @Sendable (ObjectIdentifier) -> Void) {
            self.onEnd = onEnd
        }

        func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
            notifyEnd(of: utterance)
        }

        func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
            notifyEnd(of: utterance)
        }

        private func notifyEnd(of utterance: AVSpeechUtterance) {
            let identifier = ObjectIdentifier(utterance)
            Task { @MainActor in onEnd(identifier) }
        }
    }
}
