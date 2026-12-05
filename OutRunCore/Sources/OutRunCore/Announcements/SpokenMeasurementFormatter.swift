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

/// Formats measurements and durations with wide unit names and their numbers spelled out, like "three kilometers" or "five minutes
/// and twenty-seven seconds", so a speech model reads them reliably.
///
/// Numbers ending in one agree with the gender of their unit in German, Spanish and French, for example "eine Stunde" or "veintiún
/// kilómetros", as the system spells them out in the masculine or neutral form only. In Spanish this includes decimals before feminine
/// units, like "una coma cinco millas", where the agreement is optional but prevailing. The Dutch number one is written "één", so it is
/// not read as the article "een". British English numbers include "and", like "one hundred and one", which the system leaves out.
/// Non-breaking spaces, which French puts before units, are replaced with plain ones.
struct SpokenMeasurementFormatter {

    /// Words of measurement units that are feminine, by language code.
    private static let feminineUnitWords: [String: Set<String>] = [
        "de": ["stunde", "minute", "sekunde", "meile"],
        "es": ["hora", "horas", "milla", "millas"],
        "fr": ["heure", "heures", "minute", "minutes", "seconde", "secondes"],
    ]

    private let locale: Locale
    private let languageCode: String
    private let spellOutFormatter = NumberFormatter()

    init(locale: Locale) {
        self.locale = locale
        languageCode = locale.language.languageCode?.identifier ?? "en"
        spellOutFormatter.locale = locale
        spellOutFormatter.numberStyle = .spellOut
    }

    /// - parameter fractionDigits: The value is rounded to this many fraction digits, as spelled out numbers are not rounded.
    func string<UnitType: Dimension>(from measurement: Measurement<UnitType>, fractionDigits: Int = 1) -> String {
        let scale = pow(10, Double(fractionDigits))
        let value = (measurement.value * scale).rounded() / scale
        let style = Measurement<UnitType>.FormatStyle(width: .wide, locale: locale, usage: .asProvided)
        var attributed = Measurement(value: value, unit: measurement.unit).formatted(style.attributed)
        let valueRanges = attributed.runs.filter { $0.measurement == .value }.map(\.range)
        guard let first = valueRanges.first, let last = valueRanges.last, let spelledOut = spelledOut(value) else {
            return String(attributed.characters)
        }
        let unitWord = attributed.runs
            .first { $0.measurement == .unit }
            .map { String(attributed[$0.range].characters).prefix { $0.isLetter }.lowercased() }
        let replacement = agreeing(spelledOut, isInteger: value.rounded() == value, withUnitWord: unitWord ?? "")
        attributed.replaceSubrange(first.lowerBound..<last.upperBound, with: AttributedString(replacement))
        return String(attributed.characters)
            .replacing("\u{AD}", with: "")
            .replacing(/[\u{A0}\u{202F}]/, with: " ")
    }

    /// Formats the duration rounded to seconds in hours, minutes and seconds, leaving out those that are zero.
    func string(from duration: TimeInterval) -> String {
        let seconds = Int(duration.rounded())
        let components: [(value: Int, unit: UnitDuration)] = [
            (seconds / 3600, .hours),
            (seconds / 60 % 60, .minutes),
            (seconds % 60, .seconds),
        ]
        let parts = components
            .filter { $0.value > 0 }
            .map { string(from: Measurement(value: Double($0.value), unit: $0.unit), fractionDigits: 0) }
        guard !parts.isEmpty else {
            return string(from: Measurement(value: 0, unit: UnitDuration.seconds), fractionDigits: 0)
        }
        return parts.formatted(.list(type: .and).locale(locale))
    }

    private func spelledOut(_ value: Double) -> String? {
        let isBritishEnglish = locale.language.languageCode == .english && locale.region == .unitedKingdom
        guard isBritishEnglish, value.rounded() == value, value >= 100, value.truncatingRemainder(dividingBy: 100) != 0 else {
            return spellOutFormatter.string(from: NSNumber(value: value))
        }
        let remainder = value.truncatingRemainder(dividingBy: 100)
        guard let hundreds = spellOutFormatter.string(from: NSNumber(value: value - remainder)),
              let rest = spellOutFormatter.string(from: NSNumber(value: remainder))
        else { return nil }
        return "\(hundreds) and \(rest)"
    }

    /// Adapts the form of a spelled out number ending in one to the gender of its unit.
    private func agreeing(_ spelledOut: String, isInteger: Bool, withUnitWord unitWord: String) -> String {
        let isFeminine = Self.feminineUnitWords[languageCode]?.contains(unitWord) ?? false
        return switch languageCode {
        case "de" where isInteger && spelledOut == "eins":
            isFeminine ? "eine" : "ein"
        case "es" where isInteger && spelledOut.hasSuffix("uno"):
            if isFeminine {
                spelledOut.dropLast() + "a"
            } else {
                spelledOut == "veintiuno" ? "veintiún" : String(spelledOut.dropLast())
            }
        case "es" where !isInteger && isFeminine:
            spelledOut.replacing(/uno(?= coma )/, with: "una")
        case "fr" where isInteger && spelledOut.hasSuffix("un") && isFeminine:
            spelledOut + "e"
        case "nl":
            spelledOut.replacing(/^een(?= komma |$)/, with: "één")
        default:
            spelledOut
        }
    }
}
