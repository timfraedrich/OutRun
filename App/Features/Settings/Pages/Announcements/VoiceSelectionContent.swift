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

import OutRunCore
import SwiftUI

/// Lists the voices of the speech model to select the one announcements are spoken with, each with a button to hear its sample.
struct VoiceSelectionContent: View {

    @Environment(\.self) private var environment
    @Environment(UserPreferences.self) private var userPreferences

    /// Whether the speech model is installed and speaks the announcement language.
    let isVoiceAvailable: Bool
    let isLoadingVoice: Bool
    /// The identifier of the voice a sample is being spoken with, `nil` if none is.
    let sampleVoice: String?
    let speakSample: (_ voice: String) -> Void
    let stopSample: () -> Void

    var body: some View {
        List {
            section("announcement_settings_voices_female", voices: SpeechModelStore.voiceIdentifiers.filter { $0.hasPrefix("F") })
            section("announcement_settings_voices_male", voices: SpeechModelStore.voiceIdentifiers.filter { !$0.hasPrefix("F") })
        }
        .navigationTitle("announcement_settings_voice_selection")
        .toolbarTitleDisplayMode(.inline)
    }

    private func section(_ titleKey: LocalizedStringKey, voices: [String]) -> some View {
        Section(titleKey) {
            ForEach(voices, id: \.self) { voice in
                voiceRow(voice)
            }
        }
    }

    @ViewBuilder
    private func voiceRow(_ voice: String) -> some View {
        let primaryStyle = Color.primary.resolve(in: environment)
        let isSelected = userPreferences.announcementVoice == voice
        Button {
            userPreferences.announcementVoice = voice
        } label: {
            Label {
                LabeledContent {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(.tint)
                        .opacity(isSelected ? 1 : 0)
                } label: {
                    Text(voiceName: voice)
                        .foregroundStyle(primaryStyle)
                }
            } icon: {
                let isPlaying = sampleVoice == voice
                let isOtherPlaying = sampleVoice != nil && !isPlaying
                let isDisabled = !isVoiceAvailable || isLoadingVoice
                Button {
                    stopSample()
                    if sampleVoice != voice {
                        speakSample(voice)
                    }
                } label: {
                    if isPlaying && isLoadingVoice {
                        ProgressView()
                    } else {
                        Image(systemName: "speaker.wave.3")
                            .symbolEffect(.variableColor.iterative, isActive: isPlaying)
                    }
                }
                .foregroundStyle(isDisabled ? .tertiary : isOtherPlaying ? .secondary : .primary)
                .tint(isDisabled ? AnyShapeStyle(primaryStyle) : nil)
                .accessibilityLabel(isPlaying ? Text("announcement_settings_sample_stop") : Text("recording_settings_announcement_sample"))
                .disabled(isDisabled)
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private extension VoiceSelectionContent {

    init(previewing sampleVoice: String?, isLoadingVoice: Bool = false) {
        self.init(
            isVoiceAvailable: true,
            isLoadingVoice: isLoadingVoice,
            sampleVoice: sampleVoice,
            speakSample: { _ in },
            stopSample: {}
        )
    }
}

#Preview("Voice Selection") {
    NavigationStack {
        VoiceSelectionContent(previewing: nil)
    }
    .environment(UserPreferences(preferences: [:]))
}

#Preview("Voice Sample Playing") {
    NavigationStack {
        VoiceSelectionContent(previewing: "M2")
    }
    .environment(UserPreferences(preferences: [:]))
}

#Preview("Voice Sample Loading") {
    NavigationStack {
        VoiceSelectionContent(previewing: "F3", isLoadingVoice: true)
    }
    .environment(UserPreferences(preferences: [:]))
}
