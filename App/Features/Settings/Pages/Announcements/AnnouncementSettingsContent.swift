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

struct AnnouncementSettingsContent: View {

    @Environment(UserPreferences.self) private var userPreferences
    @State private var isDownloadSheetPresented = false
    @State private var presentedDocument: LegalDocument?
    @State private var confirmDelete = false

    let modelState: SpeechModelStore.State
    /// The rough size of the speech model download in bytes.
    let downloadSize: Int64
    /// The rough storage space the installed speech model takes up in bytes.
    let installedSize: Int64
    /// Whether the speech model is installed and speaks the announcement language.
    let isVoiceAvailable: Bool
    let isLoadingVoice: Bool
    let isSpeakingSample: Bool
    let downloadVoice: () -> Void
    let cancelDownload: () -> Void
    let deleteVoice: () -> Void
    let speakSample: () -> Void
    let showVoiceSelection: () -> Void

    /// Shows announcements as disabled without the speech model, while keeping the stored preference for when it is installed.
    private var announcementsEnabled: Binding<Bool> {
        Binding {
            isVoiceAvailable && userPreferences.announcementsEnabled
        } set: { isEnabled in
            userPreferences.announcementsEnabled = isEnabled
        }
    }

    private var speakSampleDisabled: Bool {
        !isVoiceAvailable || isLoadingVoice || isSpeakingSample
    }

    var body: some View {
        @Bindable var userPreferences = userPreferences
        Form {
            Section {
                Toggle("recording_settings_announcements_enabled", isOn: announcementsEnabled)
                    .disabled(!isVoiceAvailable)
                Picker("recording_settings_announcement_output", selection: $userPreferences.announcementOutput) {
                    ForEach(AnnouncementOutput.allCases, id: \.self) { output in
                        Text(output.displayName).tag(output)
                    }
                }
                .disabled(!announcementsEnabled.wrappedValue)
            } footer: {
                VStack(alignment: .leading, spacing: .small) {
                    Text("recording_settings_announcements_enabled_description")
                    Text("recording_settings_announcement_output_description")
                }
            }

            Section {
                voiceContent
            } header: {
                Text("announcement_settings_voice")
            } footer: {
                if modelState.isInstalled {
                    Text("voice_download_ai_disclosure")
                } else {
                    Text("announcement_settings_voice_download_description_\(formatted(downloadSize))_\(formatted(installedSize))")
                }
            }

            if modelState.isInstalled {
                Section {
                    NavigationLinkButton(LegalDocument.voiceModelLicense.title) {
                        presentedDocument = .voiceModelLicense
                    }
                    .buttonStyle(.plain)
                    Button("announcement_settings_voice_delete", systemImage: "trash", role: .destructive) {
                        confirmDelete = true
                    }
                    .foregroundStyle(.red)
                    .confirmationDialog("announcement_settings_voice_delete", isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button("remove", role: .destructive, action: deleteVoice)
                    } message: {
                        Text("announcement_settings_voice_delete_confirmation_message_\(formatted(downloadSize))")
                    }
                } footer: {
                    Text("announcement_settings_voice_installed_description_\(formatted(installedSize))")
                }
            }
        }
        .navigationTitle("recording_settings_announcements")
        .toolbarTitleDisplayMode(.inline)
        .legalDocumentSheet($presentedDocument)
        .sheet(isPresented: $isDownloadSheetPresented) {
            NavigationStack {
                VoiceDownloadSheet {
                    userPreferences.voiceModelLicenseAcceptanceDate = .now
                    downloadVoice()
                }
            }
        }
    }

    @ViewBuilder private var voiceContent: some View {
        switch modelState {
        case .notInstalled:
            downloadButton
        case .downloading(let progress):
            Label {
                Text("announcement_settings_voice_downloading")
            } icon: {
                downloadProgressIndicator(progress)
            }
            Button("cancel", role: .cancel, action: cancelDownload)
        case .installing:
            Label {
                Text("announcement_settings_voice_installing")
            } icon: {
                ProgressView()
            }
        case .failed(let error):
            Label {
                Text(failureReason(error))
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            Button("announcement_settings_voice_download_retry", systemImage: "arrow.clockwise", action: startDownload)
        case .installed:
            NavigationLinkButton(action: showVoiceSelection) {
                LabeledContent {
                    Text(voiceName: userPreferences.announcementVoice)
                } label: {
                    Text("announcement_settings_voice_selection")
                }
            }
            .buttonStyle(.plain)
            sampleButton
        }
    }

    private var downloadButton: some View {
        Button(action: startDownload) {
            Label {
                LabeledContent {
                    Text(formatted(downloadSize))
                } label: {
                    Text("announcement_settings_voice_download_action")
                }
            } icon: {
                Image(systemName: "arrow.down.circle")
            }
        }
    }

    private var sampleButton: some View {
        Button(action: speakSample) {
            Label {
                LabeledContent {
                    if isLoadingVoice {
                        HStack {
                            Text("announcement_settings_voice_preparing")
                            ProgressView()
                        }
                    } else if isSpeakingSample {
                        Text("announcement_settings_sample_playing")
                    }
                } label: {
                    Text("recording_settings_announcement_sample")
                        .foregroundStyle(.tint)
                }
            } icon: {
                Image(systemName: "speaker.wave.3")
                    .symbolEffect(.variableColor.iterative, isActive: isSpeakingSample && !isLoadingVoice)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(speakSampleDisabled)
    }

    /// Downloads the voice right away if its license was accepted before, otherwise asks to accept it first.
    private func startDownload() {
        if userPreferences.voiceModelLicenseAcceptanceDate == nil {
            isDownloadSheetPresented = true
        } else {
            downloadVoice()
        }
    }

    private func failureReason(_ error: any Error) -> LocalizedStringKey {
        switch (error as? URLError)?.code {
        case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
             .dataNotAllowed, .internationalRoamingOff:
            "announcement_settings_voice_download_failed_offline"
        default:
            "announcement_settings_voice_download_failed"
        }
    }

    /// Draws the download symbol according to the progress, falling back to an indeterminate indicator before iOS 26.
    @ViewBuilder
    private func downloadProgressIndicator(_ progress: Double) -> some View {
        if #available(iOS 26.0, *) {
            Image(systemName: "arrow.down.circle", variableValue: progress)
                .symbolVariableValueMode(.draw)
                .foregroundStyle(.tint)
                .accessibilityLabel(Text(progress, format: .percent.precision(.fractionLength(0))))
        } else {
            ProgressView()
        }
    }

    private func formatted(_ size: Int64) -> String {
        size.formatted(.byteCount(style: .file))
    }
}

private extension AnnouncementSettingsContent {

    init(previewing modelState: SpeechModelStore.State, isLoadingVoice: Bool = false) {
        self.init(
            modelState: modelState,
            downloadSize: 90_000_000,
            installedSize: 130_000_000,
            isVoiceAvailable: modelState.isInstalled,
            isLoadingVoice: isLoadingVoice,
            isSpeakingSample: false,
            downloadVoice: {},
            cancelDownload: {},
            deleteVoice: {},
            speakSample: {},
            showVoiceSelection: {}
        )
    }
}

#Preview("Voice Not Installed") {
    NavigationStack {
        AnnouncementSettingsContent(previewing: .notInstalled)
    }
    .environment(UserPreferences(preferences: [:]))
}

#Preview("Voice Downloading") {
    NavigationStack {
        AnnouncementSettingsContent(previewing: .downloading(progress: 0.4))
    }
    .environment(UserPreferences(preferences: [:]))
}

#Preview("Voice Installing") {
    NavigationStack {
        AnnouncementSettingsContent(previewing: .installing)
    }
    .environment(UserPreferences(preferences: [:]))
}

#Preview("Voice Installed Preparing") {
    NavigationStack {
        AnnouncementSettingsContent(previewing: .installed, isLoadingVoice: true)
    }
    .environment(UserPreferences(preferences: [:]))
}

#Preview("Voice Installed") {
    NavigationStack {
        AnnouncementSettingsContent(previewing: .installed)
    }
    .environment(UserPreferences(preferences: [:]))
}

#Preview("Voice Download Failed") {
    NavigationStack {
        AnnouncementSettingsContent(previewing: .failed(URLError(.notConnectedToInternet)))
    }
    .environment(UserPreferences(preferences: [:]))
}
