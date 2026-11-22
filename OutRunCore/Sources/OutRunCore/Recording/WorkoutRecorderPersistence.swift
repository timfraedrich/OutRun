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

import Foundation

/// The persistence operations a ``WorkoutRecorder`` uses to record a workout, implemented by ``Database``.
protocol WorkoutRecorderPersistence: Sendable {

    func fetchUser() async throws -> RawUser

    func fetchLatestWorkoutType() async -> WorkoutType?

    func userStream() async throws -> (stream: AsyncThrowingStream<RawUser?, Error>, task: Task<Void, Never>)

    func initializeWorkout(with type: WorkoutType, startDate: Date) async throws -> RawWorkout

    func continueWorkout(with identifier: UUID, continueDate: Date) async throws -> RawWorkout

    func recoverUnfinishedWorkout() async throws -> (workout: RawWorkout, runningPause: RunningPause)?

    func addRouteSample(
        _ sample: RawWorkoutRouteDataSample,
        toWorkoutWith identifier: UUID,
        updatedDistance: Double,
        updatedEnergy: Double?,
        updatedRepetitions: Int?,
        endedPause: RawWorkoutPause?,
        runningPause: RunningPause?
    ) async throws

    func updatePauses(ofWorkoutWith identifier: UUID, endedPause: RawWorkoutPause?, runningPause: RunningPause?) async throws

    func finalizeWorkout(
        with identifier: UUID,
        endDate: Date,
        distance: Double,
        energy: Double?,
        endedPause: RawWorkoutPause?
    ) async throws -> RawWorkout?

    @discardableResult
    func changeWorkoutType(ofWorkoutWith identifier: UUID, to type: WorkoutType, updatedEnergy: Double?) async throws -> RawWorkout

    func delete(workoutWithIdentifier identifier: UUID) async throws
}

extension Database: WorkoutRecorderPersistence {}
