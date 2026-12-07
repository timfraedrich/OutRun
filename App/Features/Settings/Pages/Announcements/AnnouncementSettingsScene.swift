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
import TFRouting

struct AnnouncementSettingsScene: View {

    @Environment(OutRunCore.self) private var core
    @Environment(RouterNode.self) private var node

    var body: some View {
        if let announcementService = core.announcementService {
            AnnouncementSettingsContent(
                modelState: announcementService.modelStore.state,
                downloadSize: announcementService.modelStore.approximateDownloadSize,
                installedSize: announcementService.modelStore.approximateInstalledSize,
                isVoiceAvailable: announcementService.isVoiceAvailable,
                isLoadingVoice: announcementService.isLoadingVoice,
                isSpeakingSample: announcementService.isSpeakingSample,
                downloadVoice: announcementService.modelStore.download,
                cancelDownload: announcementService.modelStore.cancelDownload,
                deleteVoice: { Task { await announcementService.deleteVoice() } },
                speakSample: { announcementService.speakSample() },
                showVoiceSelection: { node.route(SettingsPageRoute.announcementVoice) }
            )
            .task { await announcementService.keepVoiceLoaded() }
        }
    }
}
