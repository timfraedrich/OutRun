//
// OutRun
// Copyright (C) 2025 Tim Fraedrich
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

/// The configuration to set up functionality for OutRunCore.
public struct OutRunCoreConfiguration {
    
    /// A name used for the SwiftData ModelContainer and subsequently the database file if writing to disk.
    public var containerName: String?
    /// Indicates whether the database should only be held in memory rather than being written to disk.
    /// - warning: Setting this option to `true` will result in all data being lost on app termination.
    public var isStoredInMemoryOnly: Bool
    /// The identifier of the app group in which the database and settings should be stored.
    public var appGroupIdentifier: String?
    
    /// Indicates whether the altitude should be recorded using the barometer in addition to the altitude provided with locations.
    public var recordsPreciseAltitude: Bool
    /// Indicates whether steps should be recorded during a workout.
    /// - warning: Recording steps is currently not supported, setting this option to `true` will cause a fatal error on initialization
    /// of the core.
    public var recordsSteps: Bool

    /// Indicates whether a live activity with ``WorkoutAttributes`` should be shown while a workout is recorded.
    /// - note: Requires `NSSupportsLiveActivities` in the Info.plist of the app and a widget extension providing an
    /// `ActivityConfiguration` for ``WorkoutAttributes``.
    public var showsWorkoutLiveActivity: Bool

    /// Indicates whether workout events, like pauses and completed splits, should be announced by voice while a workout is recorded,
    /// according to the user preferences. See ``OutRunCore/announcementService``.
    /// - note: Requires the `audio` background mode in the Info.plist of the app to speak while it is in the background.
    public var announcesWorkoutEvents: Bool
    
    public init(
        containerName: String? = nil,
        isStoredInMemoryOnly: Bool = false,
        appGroupIdentifier: String? = nil,
        recordsPreciseAltitude: Bool = false,
        recordsSteps: Bool = false,
        showsWorkoutLiveActivity: Bool = false,
        announcesWorkoutEvents: Bool = false
    ) {
        self.containerName = containerName
        self.isStoredInMemoryOnly = isStoredInMemoryOnly
        self.appGroupIdentifier = appGroupIdentifier
        self.recordsPreciseAltitude = recordsPreciseAltitude
        self.recordsSteps = recordsSteps
        self.showsWorkoutLiveActivity = showsWorkoutLiveActivity
        self.announcesWorkoutEvents = announcesWorkoutEvents
    }
}
