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

struct VoiceSelectionScene: View {

    @Environment(OutRunCore.self) private var core

    var body: some View {
        if let announcementService = core.announcementService {
            VoiceSelectionContent(
                isVoiceAvailable: announcementService.isVoiceAvailable,
                isLoadingVoice: announcementService.isLoadingVoice,
                sampleVoice: announcementService.sampleVoice,
                speakSample: announcementService.speakSample,
                stopSample: announcementService.stopSample
            )
            .task { await announcementService.keepVoiceLoaded() }
        }
    }
}
