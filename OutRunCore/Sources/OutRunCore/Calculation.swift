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
import Charts
import CoreLocation
import NIOCore

public enum Calculation {
    
    // TODO: Use more advanced energy calculation.
    /// - returns: The calculated energy in joules.
    public static func calculateBurnedEnergy(weight: Double?, distance: Double, workoutType: WorkoutType) -> Double? {
        guard let weight else { return nil }
        // calories == MET ( speed ( kilometers / hours ) * METSpeedMultiplier ) * weight * hours
        //          == kilometers / hours * METSpeedMultiplier * weight * hours
        //          == kilometers * METSpeedMultiplier * weight
        let kcalValue = distance / 1000 * workoutType.METSpeedMultiplier * weight
        return UnitEnergy.kilocalories.converter.baseUnitValue(fromValue: kcalValue)
    }
    
    static func calculateBaseSpeedUnitValue(kilometersPerHour: Double) -> Double {
        UnitSpeed.kilometersPerHour.converter.baseUnitValue(fromValue: kilometersPerHour)
    }
    
    typealias ElevationTouple = (ascent: Float, descent: Float)
    
    /// Computes the elevation changes (ascending and descending) from altitudes of a workouts route
    /// - parameter altitudes: the provided elevations from the route data samples
    /// - returns: Returns the calculated ascending and descending altitude in a touple of two values if the altitudes collection had at
    /// least two values.
    static func calculateElevationData(from altitudes: [Float]) -> ElevationTouple? {
        guard !altitudes.isEmpty, altitudes.count > 1 else { return nil }
        var ascent: Float = 0, descent: Float = 0
        let threshold: Float = 0.5 // a threshold to filter slight variation due to measurment errors
        var lastConsideredRoundedAltitude: Float?
        for i in altitudes.indices {
            var sum: Float = 0, count: Float = 0
            for j in (i - 5)...(i + 5) where j >= 0 && j < altitudes.count {
                sum += altitudes[j]
                count += 1
            }
            let roundedAltitude = (sum / count)
            guard let lastRounded = lastConsideredRoundedAltitude else {
                lastConsideredRoundedAltitude = roundedAltitude
                continue
            }
            let difference = roundedAltitude - lastRounded
            guard abs(difference) >= threshold else { continue }
            if difference > 0 {
                ascent += difference
            } else if difference < 0 {
                descent += -difference
            }
            lastConsideredRoundedAltitude = roundedAltitude
        }
        return (ascent, descent)
    }
    
    static func calculatePauseDuration(pauses: [any WorkoutPauseProtocol]) -> TimeInterval {
        pauses.reduce(TimeInterval(), { $0 + $1.duration })
    }
    
    static func calculateActiveDuration(startDate: Date, endDate: Date?, pauses: [any WorkoutPauseProtocol]) -> TimeInterval? {
        guard let endDate else { return nil }
        return startDate.distance(to: endDate) - calculatePauseDuration(pauses: pauses)
    }
    
    static func calculateAverageHeartRate(heartRates: [any WorkoutHeartRateDataSampleProtocol]) -> UInt8? {
        guard !heartRates.isEmpty else { return nil }
        return UInt8(heartRates.reduce(0) { $0 + Double($1.heartRate) } / Double(heartRates.count))
    }
    
    static func calculateMaximumHeartRate(heartRates: [any WorkoutHeartRateDataSampleProtocol]) -> UInt8? {
        guard !heartRates.isEmpty else { return nil }
        return heartRates.map(\.heartRate).max()
    }
    
    static func calculateAverageSpeed(distance: Double, startDate: Date, endDate: Date?, pauses: [any WorkoutPauseProtocol]) -> Measurement<UnitSpeed> {
        let activeDuration = calculateActiveDuration(startDate: startDate, endDate: endDate, pauses: pauses)
        return calculateAverageSpeed(distance: distance, activeDuration: activeDuration)
    }
    
    static func calculateAverageSpeed(distance: Double, activeDuration: TimeInterval?) -> Measurement<UnitSpeed> {
        guard let activeDuration, activeDuration > 0, distance > 0
        else { return .init(value: 0, unit: .metersPerSecond) }
        return .init(value: distance / activeDuration, unit: .metersPerSecond)
    }
    
    static func calculateTopSpeed(route: [any WorkoutRouteDataSampleProtocol]) -> Measurement<UnitSpeed>? {
        var topSpeed: Float?
        for routeSample in route where routeSample.speed > 0 {
            guard topSpeed == nil || routeSample.speed > topSpeed ?? 0 else { continue }
            topSpeed = routeSample.speed
        }
        guard let topSpeed else { return nil }
        return .init(value: Double(topSpeed), unit: .metersPerSecond)
    }
    
    static func calculateEnergyPerMinute(energy: Double?, startDate: Date, endDate: Date?, pauses: [any WorkoutPauseProtocol]) -> Measurement<UnitEnergy>? {
        guard let energy, let activeDuration = calculateActiveDuration(startDate: startDate, endDate: endDate, pauses: pauses)
        else { return nil }
        let minutes = UnitDuration.minutes.converter.value(fromBaseUnitValue: activeDuration)
        return .init(value: energy / minutes, unit: .joules)
    }
    
    static func calculateElevationData(from route: [any WorkoutRouteDataSampleProtocol]) -> Calculation.ElevationTouple? {
        let altitudes = route.compactMap({ $0.altitude > 0 ? $0.altitude : nil })
        return Calculation.calculateElevationData(from: altitudes)
    }
    
    /**
     Computes pauses from workout event data.
     - parameter events: The events from which the pauses are supposed to be calculated
     - parameter workoutStart: The start date of the workout to which the pauses are linked
     - parameter workoutEnd: The start date of the workout to which the pauses are linked
     - parameter minimumDuration: The minimum duration of a pause object. Objects with smaller duration will be filtered out. Provided
       values must be larger than 0.
     - returns: The calculated pause objects
     - complexity: O(*n* log *n*) in the number of events *n*.
     
     Workout event data might be inconsistent, in which case we try to recover pauses as follows:
     - Pauses that extend over the start or end of the workout (start...end) get trimmed at the start or end.
     - Overlapping pauses get merged if their types match
     - User initiated pauses take precedence over automatic pauses
     - Pauses of duration under 1s are ignored
     
     To illustrate, here is an example with user initiated (+) and automatic pauses (\*):
     ```
       start.................................end
     
       |---------------ORIGINAL----------------|
     
            +++++++             ++++
                         +++++++++
     ***     *****            *******        *****
     
       |---------------CONVERTED---------------|
     
            +++++++      +++++++++++         ***
     ```
     */
    public static func calculatePauses(
        from events: [PauseEvent],
        workoutStart: Date,
        workoutEnd: Date,
        minimumDuration: TimeInterval = .leastNonzeroMagnitude
    ) -> [RawWorkoutPause] {
        let sortedEvents = events
            .map { PauseEvent(date: max(workoutStart, min(workoutEnd, $0.date)), type: $0.type) }
            .sorted { $0.date < $1.date }
        var pauses = [RawWorkoutPause]()
        var pauseStarts = CircularBuffer<Date>(initialCapacity: sortedEvents.count)
        var autoPauseStarts = CircularBuffer<Date>(initialCapacity: sortedEvents.count)
        for pauseEvent in sortedEvents {
            switch pauseEvent.type {
            case .pause:
                if pauseStarts.isEmpty, let firstAutoPauseStart = autoPauseStarts.first {
                    pauses.append(.init(startDate: firstAutoPauseStart, endDate: pauseEvent.date, userInitiated: false))
                }
                pauseStarts.append(pauseEvent.date)
            case .autoPause:
                autoPauseStarts.append(pauseEvent.date)
            case .resume:
                guard let start = pauseStarts.popLast(), pauseStarts.isEmpty else { continue }
                pauses.append(.init(startDate: start, endDate: pauseEvent.date, userInitiated: true))
            case .autoResume:
                guard let potentialStart = autoPauseStarts.popLast(), autoPauseStarts.isEmpty, pauseStarts.isEmpty else { continue }
                let start = if let lastPauseEnd = pauses.last?.endDate { max(potentialStart, lastPauseEnd) } else { potentialStart }
                pauses.append(.init(startDate: start, endDate: pauseEvent.date, userInitiated: false))
            }
        }
        if let pauseStart = pauseStarts.first {
            pauses.append(.init(startDate: pauseStart, endDate: workoutEnd, userInitiated: true))
        } else if let autoPauseStart = autoPauseStarts.first {
            pauses.append(.init(startDate: autoPauseStart, endDate: workoutEnd, userInitiated: false))
        }
        let safeMinimumDuration = max(minimumDuration, .leastNonzeroMagnitude)
        return pauses.filter { $0.duration >= safeMinimumDuration }
    }
    
    /// Merges adjacent and overlapping pauses into continuous intervals, disregarding whether they were user initiated.
    public static func calculateMergedPauseIntervals(from pauses: [any WorkoutPauseProtocol]) -> [DateInterval] {
        let sortedPauses = pauses.sorted(using: KeyPathComparator(\.startDate))
        var intervals = [DateInterval]()
        for pause in sortedPauses {
            if let last = intervals.last, pause.startDate <= last.end {
                intervals[intervals.count - 1].end = max(last.end, pause.endDate)
            } else {
                intervals.append(.init(start: pause.startDate, end: pause.endDate))
            }
        }
        return intervals
    }
    
    public typealias SectionedSamples<Sample> = CategorizedArray<Bool, Sample>
    
    /// Calculates the sections of samples defined by the provided pauses, where a section is a uninterrupted non-empty subsequence of
    /// samples.
    /// - note: This function assumes that the samples are sorted in ascending order by the provided timestampKeyPath and that the pauses
    /// are sorted by their startDate and do not overlap.
    /// - returns: A CategorizedArray of the provided Sample type with Category Bool. The boolean value indicates whether the elements were
    /// not recorded during a pause.
    public static func calculateSectionedSamples<Sample>(
        from samples: [Sample],
        timestampKeyPath: KeyPath<Sample, Date>,
        pauses: [any WorkoutPauseProtocol]
    ) -> SectionedSamples<Sample> {
        guard !samples.isEmpty else { return [] }
        guard !pauses.isEmpty else { return [(true, samples)] }
        var sectionedSamples: CategorizedArray<Bool, Sample> = []
        var pauseIndex = 0
        var pause: any WorkoutPauseProtocol { pauses[pauseIndex] }
        sampleIteration: for (sampleIndex, sample) in samples.enumerated() {
            let timestamp = sample[keyPath: timestampKeyPath]
            var passedPause = false
            while pause.endDate < timestamp {
                passedPause = true
                let nextPauseIndex = pauses[pauseIndex...].index(after: pauseIndex)
                if pauses.indices.contains(nextPauseIndex) {
                    pauseIndex = nextPauseIndex
                } else {
                    // In this case we know there are no more pauses coming after the current sample.
                    // We can add the remaining samples as their own section at the end.
                    sectionedSamples.append((true, Array(samples[sampleIndex...])))
                    break sampleIteration
                }
            }
            switch timestamp {
            case ...pause.startDate:
                if !passedPause, sectionedSamples.last?.category == true {
                    sectionedSamples[sectionedSamples.count - 1].elements.append(sample)
                } else {
                    sectionedSamples.append((true, [sample]))
                }
            case pause.startDate...pause.endDate:
                if sectionedSamples.last?.category == false {
                    sectionedSamples[sectionedSamples.count - 1].elements.append(sample)
                } else {
                    sectionedSamples.append((false, [sample]))
                }
            default:
                fatalError("This case should not be reachable")
            }
        }
        return sectionedSamples
    }
    
    public typealias SectionedValues<Value> = CategorizedArray<Bool, (timestamp: Date, value: Value)>
    
    public static func calculateSectionedValues<Sample, Value, MappedValue: Numeric & Comparable & Plottable>(
        from sectionedSamples: CategorizedArray<Bool, Sample>?,
        for valueKeyPath: KeyPath<Sample, Value>,
        and timestampKeyPath: KeyPath<Sample, Date>,
        mapping: (Value) -> MappedValue?
    ) -> SectionedValues<MappedValue>? {
        guard let sectionedSamples, !sectionedSamples.isEmpty else { return nil }
        let result: SectionedValues<MappedValue> = sectionedSamples.compactMap { active, samples in
            let filteredValues = samples.compactMap { sample -> (Date, MappedValue)? in
                guard let value = mapping(sample[keyPath: valueKeyPath]) else { return nil }
                return (sample[keyPath: timestampKeyPath], value)
            }
            guard !filteredValues.isEmpty else { return nil }
            return (active, filteredValues)
        }
        return result.isEmpty ? nil : result
    }
    
    public static func calculateSectionedValues<Sample, Unit: Dimension>(
        from sectionedSamples: CategorizedArray<Bool, Sample>?,
        for valueKeyPath: KeyPath<Sample, Float>,
        and timestampKeyPath: KeyPath<Sample, Date>,
        sourceUnit: Unit,
        destinationUnit: Unit
    ) -> SectionedValues<Float>?{
        calculateSectionedValues(from: sectionedSamples, for: valueKeyPath, and: timestampKeyPath) { value in
            Float(Measurement(value: Double(value), unit: sourceUnit).converted(to: destinationUnit).value)
        }
    }
    
    public static func calculateSectionedValues<Sample, Unit: Dimension>(
        from sectionedSamples: CategorizedArray<Bool, Sample>?,
        for valueKeyPath: KeyPath<Sample, Float?>,
        and timestampKeyPath: KeyPath<Sample, Date>,
        sourceUnit: Unit,
        destinationUnit: Unit
    ) -> SectionedValues<Float>?{
        calculateSectionedValues(from: sectionedSamples, for: valueKeyPath, and: timestampKeyPath) { value in
            guard let value else { return nil }
            return Float(Measurement(value: Double(value), unit: sourceUnit).converted(to: destinationUnit).value)
        }
    }
    
    public static func calculateDistance(from route: [any WorkoutRouteDataSampleProtocol], and pauses: [any WorkoutPauseProtocol]) -> Double? {
        guard !route.isEmpty else { return nil }
        let sortedRoute = route.sorted(using: KeyPathComparator(\.timestamp))
        let sortedPauses = pauses.sorted(using: KeyPathComparator(\.startDate))
        let sectionedRoute = calculateSectionedSamples(from: sortedRoute, timestampKeyPath: \.timestamp, pauses: sortedPauses)
        var distance = 0.0
        for (active, samples) in sectionedRoute where active {
            var lastLocation: CLLocation?
            for sample in samples {
                let location = CLLocation(routeSample: sample)
                distance += lastLocation.map { $0.distance(from: location) } ?? 0
                lastLocation = location
            }
        }
        return distance
    }

    /// Calculates the cumulative active distance and active duration at every route sample of the workout, sorted by timestamp.
    ///
    /// Only samples with `startDate <= timestamp < endDate` are used, without an upper bound if `endDate` is `nil` (still recording).
    /// Pauses are clamped to the workout bounds, pauses outside of them or ending before they start are ignored and overlapping pauses
    /// are merged. Distance starts at `0` for the first sample and is counted like in ``calculateDistance(from:and:)``: only between
    /// consecutive samples of the same active section. The active duration is the time since `startDate` minus the merged pause time
    /// before the sample, so it stays frozen while paused.
    public static func calculateProgress(
        from route: [any WorkoutRouteDataSampleProtocol],
        pauses: [any WorkoutPauseProtocol],
        startDate: Date,
        endDate: Date?
    ) -> [WorkoutProgress] {
        let sortedRoute = route
            .filter { sample in sample.timestamp >= startDate && endDate.map({ sample.timestamp < $0 }) != false }
            .sorted(using: KeyPathComparator(\.timestamp))
        guard !sortedRoute.isEmpty else { return [] }
        let clampedPauses: [any WorkoutPauseProtocol] = pauses.compactMap { pause in
            guard pause.startDate <= pause.endDate, pause.endDate > startDate, endDate.map({ pause.startDate < $0 }) != false
            else { return nil }
            return RawWorkoutPause(
                startDate: max(pause.startDate, startDate),
                endDate: endDate.map { min(pause.endDate, $0) } ?? pause.endDate,
                userInitiated: false
            )
        }
        let pauseIntervals = calculateMergedPauseIntervals(from: clampedPauses)
        let sectioningPauses: [any WorkoutPauseProtocol] = pauseIntervals.map {
            RawWorkoutPause(startDate: $0.start, endDate: $0.end, userInitiated: false)
        }
        let sectionedRoute = calculateSectionedSamples(from: sortedRoute, timestampKeyPath: \.timestamp, pauses: sectioningPauses)
        var progress = [WorkoutProgress]()
        progress.reserveCapacity(sortedRoute.count)
        var distance = 0.0
        var pauseIndex = 0
        var completedPauseDuration: TimeInterval = 0
        for (active, samples) in sectionedRoute {
            var lastLocation: CLLocation?
            for sample in samples {
                if active {
                    let location = CLLocation(routeSample: sample)
                    distance += lastLocation.map { $0.distance(from: location) } ?? 0
                    lastLocation = location
                }
                while pauseIndex < pauseIntervals.count, pauseIntervals[pauseIndex].end <= sample.timestamp {
                    completedPauseDuration += pauseIntervals[pauseIndex].duration
                    pauseIndex += 1
                }
                var activeEnd = sample.timestamp
                if pauseIndex < pauseIntervals.count, pauseIntervals[pauseIndex].start < activeEnd {
                    activeEnd = pauseIntervals[pauseIndex].start
                }
                let activeDuration = startDate.distance(to: activeEnd) - completedPauseDuration
                progress.append(.init(distance: distance, activeDuration: activeDuration))
            }
        }
        return progress
    }

    /// Calculates the active duration at which the provided distance was reached by linear interpolation between the surrounding
    /// checkpoints.
    /// Distances before the first checkpoint are interpolated from an implicit checkpoint at `0` meters and `0` seconds.
    /// - returns: `0` for a distance of `0`, the earliest matching checkpoint's duration on an exact match, or `nil` if the progress is
    /// empty, not finite or the distance has not been reached yet.
    /// - note: `progress` must be sorted by distance, as returned by ``calculateProgress(from:pauses:startDate:endDate:)`` or appended
    /// while recording.
    /// - complexity: `O(log(n))` where `n` is the number of `WorkoutProgress` objects in `progress`.
    public static func calculateActiveDuration(atDistance distance: Double, in progress: [WorkoutProgress]) -> TimeInterval? {
        guard let last = progress.last else { return nil }
        guard distance > 0 else { return distance == 0 ? 0 : nil }
        guard last.distance.isFinite, distance <= last.distance else { return nil }
        let index = progress.binarySearch { $0.distance < distance }
        let next = progress[index]
        guard next.distance > distance else { return next.activeDuration }
        let previous = index > progress.startIndex ? progress[progress.index(before: index)] : WorkoutProgress(distance: 0, activeDuration: 0)
        let fraction = (distance - previous.distance) / (next.distance - previous.distance)
        return previous.activeDuration + fraction * (next.activeDuration - previous.activeDuration)
    }

    /// Calculates the completed split with the provided 1-based number.
    /// - returns: `nil` if the split has not been completed yet, `number` is less than `1` or `splitDistance` is not positive.
    /// - note: `progress` must be sorted by distance, as returned by ``calculateProgress(from:pauses:startDate:endDate:)`` or appended
    /// while recording.
    /// - complexity: `O(log(n))` where `n` is the number of `WorkoutProgress` objects in `progress`.
    public static func calculateSplit(number: Int, splitDistance: Double, from progress: [WorkoutProgress]) -> WorkoutSplit? {
        guard number >= 1, splitDistance > 0,
              let startDuration = calculateActiveDuration(atDistance: Double(number - 1) * splitDistance, in: progress),
              let endDuration = calculateActiveDuration(atDistance: Double(number) * splitDistance, in: progress)
        else { return nil }
        return .init(number: number, distance: splitDistance, activeDuration: endDuration - startDuration, isComplete: true)
    }

    /// Calculates all completed splits followed by a partial split for the remaining distance, if there is any.
    /// - returns: An empty array if the progress is empty or not finite or `splitDistance` is not positive.
    public static func calculateSplits(from progress: [WorkoutProgress], splitDistance: Double) -> [WorkoutSplit] {
        guard splitDistance > 0, let last = progress.last, last.distance.isFinite else { return [] }
        var splits = [WorkoutSplit]()
        while let split = calculateSplit(number: splits.count + 1, splitDistance: splitDistance, from: progress) {
            splits.append(split)
        }
        let completedDistance = Double(splits.count) * splitDistance
        guard last.distance > completedDistance,
              let startDuration = calculateActiveDuration(atDistance: completedDistance, in: progress)
        else { return splits }
        splits.append(.init(
            number: splits.count + 1,
            distance: last.distance - completedDistance,
            activeDuration: last.activeDuration - startDuration,
            isComplete: false
        ))
        return splits
    }

    // MARK: Types
    
    public struct PauseEvent {
        
        public let date: Date
        public let type: PauseEventType
        
        public init(date: Date, type: PauseEventType) {
            self.date = date
            self.type = type
        }
    }
    
    public enum PauseEventType: Int {
        case pause = 0
        case autoPause = 1
        case resume = 2
        case autoResume = 3
        
        public var isPauseStart: Bool {
            switch self {
            case .pause, .autoPause: true
            case .resume, .autoResume: false
            }
        }
    }
}
