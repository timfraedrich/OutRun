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

import SwiftUI

/// Discloses that announcements are spoken by an AI-generated voice and asks to accept the license of its model before it is downloaded.
struct VoiceDownloadSheet: View {

    @Environment(\.dismiss) private var dismiss
    @State private var acceptedLicense = false
    @State private var presentedDocument: LegalDocument?

    /// Called once the license was accepted, to record the acceptance and start the download.
    let download: () -> Void

    var body: some View {
        List {
            SetupPageHeader(
                systemImage: "waveform",
                title: "voice_download_title",
                message: "voice_download_ai_disclosure"
            )
            .listRowBackground(Color.clear)

            Section {
                Toggle(isOn: $acceptedLicense) {
                    VStack(alignment: .leading, spacing: .extraSmall) {
                        Button {
                            presentedDocument = .voiceModelLicense
                        } label: {
                            HStack(spacing: .extraSmall) {
                                Text(LegalDocument.voiceModelLicense.title)
                                Image(systemName: "arrow.up.right")
                            }
                            .fontWeight(.semibold)
                        }
                        Text("voice_download_license_confirmation")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(.accentColor)
            } footer: {
                Text("voice_download_license_description")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .closeToolbarItem()
        .legalDocumentSheet($presentedDocument)
        .customBottomSafeAreaBar(content: {
            ActionButton("announcement_settings_voice_download_action") {
                download()
                dismiss()
            }
            .disabled(!acceptedLicense)
        })
    }
}

#Preview {
    Color.clear.sheet(isPresented: .constant(true)) {
        NavigationStack {
            VoiceDownloadSheet(download: {})
        }
    }
}
