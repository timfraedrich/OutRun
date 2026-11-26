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

/// Composes the spoken text of voice announcements for ``WorkoutRecorderEvent``s.
public struct WorkoutAnnouncementComposer: Sendable {

    public init() {}

    /// Returns the text announcing the event, localized for the locale.
    /// - parameter workoutType: Decides whether a split announces its pace or its speed, see ``WorkoutType/prefersSpeedOverPace``.
    /// - parameter distanceUnit: The unit of the splits, so every split is exactly one of it long. A pace is given per mile for miles and
    /// per kilometre for any other unit.
    public func text(
        for event: WorkoutRecorderEvent,
        workoutType: WorkoutType,
        distanceUnit: UnitLength,
        speedUnit: UnitSpeed,
        locale: Locale
    ) -> String {
        let bundle = localizedBundle(for: locale)
        switch event {
        case .paused:
            return String(localized: "workout_announcement_paused", bundle: bundle, locale: locale)
        case .resumed:
            return String(localized: "workout_announcement_resumed", bundle: bundle, locale: locale)
        case .splitCompleted(let at, let duration):
            let distance = formattedDistance(at, unit: distanceUnit, locale: locale)
            if workoutType.prefersSpeedOverPace {
                let speed = formattedSpeed(splitDuration: duration, distanceUnit: distanceUnit, speedUnit: speedUnit, locale: locale)
                return String(localized: "workout_announcement_split_speed_\(distance)_\(speed)", bundle: bundle, locale: locale)
            } else if distanceUnit == .miles {
                let pace = formattedDuration(duration, locale: locale)
                return String(localized: "workout_announcement_split_pace_per_mile_\(distance)_\(pace)", bundle: bundle, locale: locale)
            } else {
                let durationPerKilometer = duration / distanceUnit.converter.baseUnitValue(fromValue: 1) * 1000
                let pace = formattedDuration(durationPerKilometer, locale: locale)
                return String(localized: "workout_announcement_split_pace_per_kilometer_\(distance)_\(pace)", bundle: bundle, locale: locale)
            }
        }
    }

    /// Returns an example text of a completed third split at a typical speed of the workout type, to preview announcements.
    public func sampleText(workoutType: WorkoutType, distanceUnit: UnitLength, speedUnit: UnitSpeed, locale: Locale) -> String {
        let unitLength = distanceUnit.converter.baseUnitValue(fromValue: 1)
        let duration = unitLength / Calculation.calculateBaseSpeedUnitValue(kilometersPerHour: sampleKilometersPerHour(for: workoutType))
        return text(
            for: .splitCompleted(at: 3 * unitLength, duration: duration.rounded()),
            workoutType: workoutType,
            distanceUnit: distanceUnit,
            speedUnit: speedUnit,
            locale: locale
        )
    }

    /// The localization of the module bundle best matching the locale, as `String(localized:)` picks the localization by the preferred
    /// languages of the process rather than its `locale`.
    private func localizedBundle(for locale: Locale) -> Bundle {
        let localization = Bundle.preferredLocalizations(from: Bundle.module.localizations, forPreferences: [locale.identifier]).first
        guard let path = Bundle.module.path(forResource: localization, ofType: "lproj"), let bundle = Bundle(path: path) else {
            return .module
        }
        return bundle
    }

    private func sampleKilometersPerHour(for workoutType: WorkoutType) -> Double {
        switch workoutType {
        case .running: 11
        case .walking: 5
        case .hiking: 4
        case .cycling: 24
        case .skating: 15
        case .unknown: 10
        }
    }

    private func formattedDistance(_ meters: Double, unit: UnitLength, locale: Locale) -> String {
        measurementFormatter(locale: locale).string(from: Measurement(value: meters, unit: UnitLength.meters).converted(to: unit))
    }

    private func formattedSpeed(splitDuration: TimeInterval, distanceUnit: UnitLength, speedUnit: UnitSpeed, locale: Locale) -> String {
        let metersPerSecond = distanceUnit.converter.baseUnitValue(fromValue: 1) / splitDuration
        return measurementFormatter(locale: locale).string(from: Measurement(value: metersPerSecond, unit: UnitSpeed.metersPerSecond).converted(to: speedUnit))
    }

    private func measurementFormatter(locale: Locale) -> MeasurementFormatter {
        let formatter = MeasurementFormatter()
        formatter.locale = locale
        formatter.unitStyle = .long
        formatter.unitOptions = .providedUnit
        formatter.numberFormatter.maximumFractionDigits = 1
        return formatter
    }

    private func formattedDuration(_ duration: TimeInterval, locale: Locale) -> String {
        let formatter = DateComponentsFormatter()
        formatter.calendar?.locale = locale
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.unitsStyle = .full
        return formatter.string(from: duration.rounded()) ?? ""
    }
}
