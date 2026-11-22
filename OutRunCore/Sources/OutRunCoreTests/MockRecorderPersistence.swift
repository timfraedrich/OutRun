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
@testable import OutRunCore

/// Delegates every call to an in-memory database while logging the start and completion of each call in order. The next call of a
/// kind can be held before it reaches the database until it is released, or made to fail instead of reaching it.
actor MockRecorderPersistence: WorkoutRecorderPersistence {

    let database: Database
    private(set) var events: [Event] = []
    private var callCount = 0
    private var armedHolds: Set<Kind> = []
    private var heldCalls: [Kind: (call: Call, continuation: CheckedContinuation<Void, Never>)] = [:]
    private var heldCallWaiters: [Kind: [CheckedContinuation<Call, Never>]] = [:]
    private var armedFailures: [Kind: any Error] = [:]

    init() async throws {
        database = try await Database(isStoredInMemoryOnly: true)
    }

    // MARK: Holding

    /// Holds the next call of the given kind before it reaches the database until ``release(_:)`` is called.
    func hold(_ kind: Kind) {
        armedHolds.insert(kind)
    }

    /// - returns: The call of the given kind currently held, as soon as one is.
    func waitUntilHeld(_ kind: Kind) async -> Call {
        if let held = heldCalls[kind] { return held.call }
        return await withCheckedContinuation { heldCallWaiters[kind, default: []].append($0) }
    }

    /// Lets the held call of the given kind continue, or disarms the hold if no such call arrived yet.
    func release(_ kind: Kind) {
        armedHolds.remove(kind)
        heldCalls.removeValue(forKey: kind)?.continuation.resume()
    }

    // MARK: Failing

    /// Makes the next call of the given kind throw the given error instead of reaching the database. A hold of that call applies first.
    func fail(_ kind: Kind, with error: any Error) {
        armedFailures[kind] = error
    }

    // MARK: Log

    /// All calls in the order they started.
    func calls() -> [Call] {
        events.filter { $0.phase == .started }.map(\.call)
    }

    /// The calls of the given kind in the order they started.
    func calls(of kind: Kind) -> [Call] {
        events.filter { $0.phase == .started && $0.call.kind == kind }.map(\.call)
    }

    /// The position of the given phase of a call in ``events``.
    func index(of phase: Phase, of call: Call) -> Int? {
        events.firstIndex { $0.call.number == call.number && $0.phase == phase }
    }

    /// The position at which the first call of the given kind reached the given phase in ``events``.
    func firstIndex(of phase: Phase, ofFirst kind: Kind) -> Int? {
        events.firstIndex { $0.call.kind == kind && $0.phase == phase }
    }

    // MARK: WorkoutRecorderPersistence

    func fetchUser() async throws -> RawUser {
        try await perform(.fetchUser) { try await database.fetchUser() }
    }

    func fetchLatestWorkoutType() async -> WorkoutType? {
        try? await perform(.fetchLatestWorkoutType) { await database.fetchLatestWorkoutType() }
    }

    func userStream() async throws -> (stream: AsyncThrowingStream<RawUser?, Error>, task: Task<Void, Never>) {
        try await perform(.userStream) { try await database.userStream() }
    }

    func initializeWorkout(with type: WorkoutType, startDate: Date) async throws -> RawWorkout {
        try await perform(.initializeWorkout) { try await database.initializeWorkout(with: type, startDate: startDate) }
    }

    func continueWorkout(with identifier: UUID, continueDate: Date) async throws -> RawWorkout {
        try await perform(.continueWorkout) { try await database.continueWorkout(with: identifier, continueDate: continueDate) }
    }

    func recoverUnfinishedWorkout() async throws -> (workout: RawWorkout, runningPause: RunningPause)? {
        try await perform(.recoverUnfinishedWorkout) { try await database.recoverUnfinishedWorkout() }
    }

    func addRouteSample(
        _ sample: RawWorkoutRouteDataSample,
        toWorkoutWith identifier: UUID,
        updatedDistance: Double,
        updatedEnergy: Double?,
        updatedRepetitions: Int?,
        endedPause: RawWorkoutPause?,
        runningPause: RunningPause?
    ) async throws {
        try await perform(
            .addRouteSample,
            sampleTimestamp: sample.timestamp,
            endedPause: endedPause,
            runningPause: runningPause,
            distance: updatedDistance
        ) {
            try await database.addRouteSample(
                sample,
                toWorkoutWith: identifier,
                updatedDistance: updatedDistance,
                updatedEnergy: updatedEnergy,
                updatedRepetitions: updatedRepetitions,
                endedPause: endedPause,
                runningPause: runningPause
            )
        }
    }

    func updatePauses(ofWorkoutWith identifier: UUID, endedPause: RawWorkoutPause?, runningPause: RunningPause?) async throws {
        try await perform(.updatePauses, endedPause: endedPause, runningPause: runningPause) {
            try await database.updatePauses(ofWorkoutWith: identifier, endedPause: endedPause, runningPause: runningPause)
        }
    }

    func finalizeWorkout(
        with identifier: UUID,
        endDate: Date,
        distance: Double,
        energy: Double?,
        endedPause: RawWorkoutPause?
    ) async throws -> RawWorkout? {
        try await perform(.finalizeWorkout, endedPause: endedPause, distance: distance) {
            try await database.finalizeWorkout(
                with: identifier,
                endDate: endDate,
                distance: distance,
                energy: energy,
                endedPause: endedPause
            )
        }
    }

    func changeWorkoutType(ofWorkoutWith identifier: UUID, to type: WorkoutType, updatedEnergy: Double?) async throws -> RawWorkout {
        try await perform(.changeWorkoutType) {
            try await database.changeWorkoutType(ofWorkoutWith: identifier, to: type, updatedEnergy: updatedEnergy)
        }
    }

    func delete(workoutWithIdentifier identifier: UUID) async throws {
        try await perform(.delete) { try await database.delete(workoutWithIdentifier: identifier) }
    }

    // MARK: Private

    private func perform<T>(
        _ kind: Kind,
        sampleTimestamp: Date? = nil,
        endedPause: RawWorkoutPause? = nil,
        runningPause: RunningPause? = nil,
        distance: Double? = nil,
        operation: () async throws -> T
    ) async throws -> T {
        callCount += 1
        let call = Call(
            number: callCount,
            kind: kind,
            sampleTimestamp: sampleTimestamp,
            endedPause: endedPause,
            runningPause: runningPause,
            distance: distance
        )
        events.append(.init(call: call, phase: .started))
        if armedHolds.remove(kind) != nil {
            await withCheckedContinuation { continuation in
                heldCalls[kind] = (call, continuation)
                heldCallWaiters.removeValue(forKey: kind)?.forEach { $0.resume(returning: call) }
            }
        }
        do {
            if let error = armedFailures.removeValue(forKey: kind) { throw error }
            let result = try await operation()
            events.append(.init(call: call, phase: .completed))
            return result
        } catch {
            events.append(.init(call: call, phase: .failed))
            throw error
        }
    }

    // MARK: - Types

    enum Kind: Hashable, Sendable {
        case fetchUser
        case fetchLatestWorkoutType
        case userStream
        case initializeWorkout
        case continueWorkout
        case recoverUnfinishedWorkout
        case addRouteSample
        case updatePauses
        case finalizeWorkout
        case changeWorkoutType
        case delete
    }

    /// A call with the arguments relevant to its kind, `nil` for the others.
    struct Call: Equatable, Sendable {
        /// The position of the call in the order the calls started.
        let number: Int
        let kind: Kind
        let sampleTimestamp: Date?
        let endedPause: RawWorkoutPause?
        let runningPause: RunningPause?
        let distance: Double?
    }

    enum Phase: Equatable, Sendable {
        case started
        case completed
        case failed
    }

    struct Event: Equatable, Sendable {
        let call: Call
        let phase: Phase
    }
}
