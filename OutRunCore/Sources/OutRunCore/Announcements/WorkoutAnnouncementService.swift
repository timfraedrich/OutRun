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

/// Speaks voice announcements for the events of a ``WorkoutRecorder``.
///
/// Announcements are spoken in the language of the app's current localization, so they match the language of its interface even if the
/// system language differs. The voice is the one of the system's speech language if it is the same language, otherwise the default voice
/// of the localization or its language. If none is installed the system default voice is used.
///
/// While speaking, other audio is ducked and spoken audio, like podcasts, is interrupted. It returns to normal once all queued
/// announcements are spoken. If announcements are restricted to headphones and they are disconnected while speaking, the announcement
/// in progress and all queued ones are stopped, so they do not continue on the speaker.
@MainActor
public final class WorkoutAnnouncementService {

    private static let logger = Logger(category: "WorkoutAnnouncementService")
    /// Outputs counting as headphones for ``AnnouncementOutput/headphones``. Car audio counts as it is personal to the user like headphones,
    /// AirPlay does not as it typically plays on shared speakers.
    private static let headphonePortTypes: Set<AVAudioSession.Port> = [
        .headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .usbAudio, .carAudio,
    ]

    private let composer = WorkoutAnnouncementComposer()
    private let synthesizer = AVSpeechSynthesizer()
    private var speechDelegate: SpeechDelegate?
    private lazy var locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
    private lazy var voice = Self.voice(for: locale)
    private weak var recorder: WorkoutRecorder?
    private var userPreferences: UserPreferences?
    private var monitoringTask: Task<Void, Never>?
    /// Retained so its identifier cannot be reused by a later utterance while it is compared against.
    private var lastUtterance: AVSpeechUtterance?
    private var isSessionActive = false
    private var routeChangeObserver: (any NSObjectProtocol)?

    init() {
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
    }

    isolated deinit {
        if let routeChangeObserver { NotificationCenter.default.removeObserver(routeChangeObserver) }
    }

    /// Announces the events of the recorder according to the user preferences until ``stopMonitoring()`` is called.
    /// - note: Monitoring a different recorder stops monitoring the previous one. The events of a recorder can only be consumed once, so
    /// monitoring it again after it was stopped announces nothing.
    func startMonitoring(_ recorder: WorkoutRecorder, userPreferences: UserPreferences) {
        monitoringTask?.cancel()
        self.recorder = recorder
        self.userPreferences = userPreferences
        let events = recorder.events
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
    /// - note: The sample is spoken even if announcements are disabled or no headphones are connected, so users can preview it.
    public func speakSample() {
        let preferences = userPreferences ?? UserPreferences(preferences: [:])
        speak(composer.sampleText(
            workoutType: recorder?.workoutType ?? .running,
            distanceUnit: preferences.safeDistanceUnit(),
            speedUnit: preferences.safeSpeedUnit(),
            locale: locale
        ))
    }

    private func announce(_ event: WorkoutRecorderEvent) {
        guard let recorder, let userPreferences, userPreferences.announcementsEnabled else { return }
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

    private func speak(_ text: String) {
        activateSession()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        lastUtterance = utterance
        synthesizer.speak(utterance)
    }

    private func routeDidChange(reason: AVAudioSession.RouteChangeReason?) {
        guard reason == .oldDeviceUnavailable, synthesizer.isSpeaking,
              userPreferences?.announcementOutput ?? .headphones == .headphones, !Self.isHeadphoneRouteActive()
        else { return }
        Self.logger.info("Stopped announcements as the headphones were disconnected.")
        synthesizer.stopSpeaking(at: .immediate)
        lastUtterance = nil
        deactivateSession()
    }

    private func speechDidEnd(_ utterance: ObjectIdentifier) {
        guard let lastUtterance, utterance == ObjectIdentifier(lastUtterance) else { return }
        self.lastUtterance = nil
        deactivateSession()
    }

    private func activateSession() {
        guard !isSessionActive else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
            try session.setActive(true)
            isSessionActive = true
        } catch {
            Self.logger.error("Failed to activate audio session: \((error as CustomDebugStringConvertible).debugDescription).")
        }
    }

    private func deactivateSession() {
        guard isSessionActive else { return }
        isSessionActive = false
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            Self.logger.error("Failed to deactivate audio session: \((error as CustomDebugStringConvertible).debugDescription).")
        }
    }

    private static func isHeadphoneRouteActive() -> Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { headphonePortTypes.contains($0.portType) }
    }

    private static func voice(for locale: Locale) -> AVSpeechSynthesisVoice? {
        let systemLanguage = AVSpeechSynthesisVoice.currentLanguageCode()
        let isSystemLanguage = Locale(identifier: systemLanguage).language.languageCode == locale.language.languageCode
        let languages = [isSystemLanguage ? systemLanguage : nil, locale.identifier(.bcp47), locale.language.languageCode?.identifier]
        guard let voice = languages.lazy.compactMap({ $0 }).compactMap(AVSpeechSynthesisVoice.init(language:)).first else {
            logger.notice("No voice installed for the announcement language, using the system default voice.")
            return nil
        }
        return voice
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
