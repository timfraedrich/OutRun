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

import Foundation
@preconcurrency import SwiftData

/// - warning: These models must not be changed, otherwise existing stores may no longer be recognized or migrated properly.
enum ModelSchemaV2_0_1: VersionedSchema {

    static let versionIdentifier = Schema.Version(2, 0, 1)
    static let models: [any PersistentModel.Type] = [
        User.self,
        Workout.self,
        WorkoutRouteDataSample.self,
        WorkoutHeartRateDataSample.self,
        WorkoutPause.self,
        WorkoutEvent.self,
        SyncServiceMapping.self,
        SyncServiceState.self,
    ]

    @Model
    final class Workout {

        @Attribute(.unique, .preserveValueOnDeletion) private(set) var id: UUID

        private(set) var rawType: WorkoutType.RawValue
        var distance: Double
        var startDate: Date
        var endDate: Date?
        var energy: Double?
        var repetitions: Int?
        var isRace: Bool

        var name: String?
        var comment: String?
        var creationDate: Date
        var lastEditDate: Date
        @Attribute(.preserveValueOnDeletion) private(set) var rawSource: WorkoutSource.RawValue

        @Relationship(deleteRule: .cascade, inverse: \WorkoutRouteDataSample.workout) var route: [WorkoutRouteDataSample] = []
        @Relationship(deleteRule: .cascade, inverse: \WorkoutHeartRateDataSample.workout) var heartRates: [WorkoutHeartRateDataSample] = []
        @Relationship(deleteRule: .cascade, inverse: \WorkoutPause.workout) var pauses: [WorkoutPause] = []
        @Relationship(deleteRule: .cascade, inverse: \WorkoutEvent.workout) var events: [WorkoutEvent] = []
        @Relationship(deleteRule: .cascade, inverse: \SyncServiceMapping.workout) var serviceMappings: [SyncServiceMapping] = []

        init(
            id: UUID,
            rawType: WorkoutType.RawValue,
            distance: Double,
            startDate: Date,
            isRace: Bool,
            creationDate: Date,
            rawSource: WorkoutSource.RawValue
        ) {
            self.id = id
            self.rawType = rawType
            self.distance = distance
            self.startDate = startDate
            self.isRace = isRace
            self.creationDate = creationDate
            self.lastEditDate = creationDate
            self.rawSource = rawSource
        }
    }

    @Model
    final class WorkoutRouteDataSample {

        var timestamp: Date
        var latitude: Double
        var longitude: Double
        var altitude: Float
        var horizontalAccuracy: Float
        var verticalAccuracy: Float
        var speed: Float

        @Relationship(deleteRule: .nullify) var workout: Workout?

        init(timestamp: Date, latitude: Double, longitude: Double, altitude: Float, horizontalAccuracy: Float, verticalAccuracy: Float, speed: Float) {
            self.timestamp = timestamp
            self.latitude = latitude
            self.longitude = longitude
            self.altitude = altitude
            self.horizontalAccuracy = horizontalAccuracy
            self.verticalAccuracy = verticalAccuracy
            self.speed = speed
        }
    }

    @Model
    final class WorkoutHeartRateDataSample {

        var heartRate: UInt8
        var timestamp: Date

        @Relationship(deleteRule: .nullify) var workout: Workout?

        init(heartRate: UInt8, timestamp: Date) {
            self.heartRate = heartRate
            self.timestamp = timestamp
        }
    }

    @Model
    final class WorkoutPause {

        var startDate: Date
        var endDate: Date
        var userInitiated: Bool

        @Relationship(deleteRule: .nullify) var workout: Workout?

        init(startDate: Date, endDate: Date, userInitiated: Bool) {
            self.startDate = startDate
            self.endDate = endDate
            self.userInitiated = userInitiated
        }
    }

    @Model
    final class WorkoutEvent {

        private(set) var rawType: WorkoutEventType.RawValue
        var timestamp: Date

        @Relationship(deleteRule: .nullify) var workout: Workout?

        init(rawType: WorkoutEventType.RawValue, timestamp: Date) {
            self.rawType = rawType
            self.timestamp = timestamp
        }
    }

    @Model
    final class SyncServiceMapping {

        var serviceIdentifier: String
        var externalId: String?
        var externalUrl: String?
        var lastEditDateSynced: Date?
        private(set) var rawSyncStatus: WorkoutSyncStatus.RawValue

        @Relationship(deleteRule: .nullify) var workout: Workout?

        init(serviceIdentifier: String, rawSyncStatus: WorkoutSyncStatus.RawValue) {
            self.serviceIdentifier = serviceIdentifier
            self.rawSyncStatus = rawSyncStatus
        }
    }
}
