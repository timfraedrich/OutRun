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
import Testing

@Suite("Spoken Measurement Formatter Tests")
struct SpokenMeasurementFormatterTests {

    struct MeasurementCase: CustomTestStringConvertible, Sendable {

        let language: String
        let value: Double
        let unit: Dimension
        let expected: String

        var testDescription: String { "\(language): \(value) \(unit.symbol)" }

        init(_ language: String, _ value: Double, _ unit: Dimension, _ expected: String) {
            self.language = language
            self.value = value
            self.unit = unit
            self.expected = expected
        }
    }

    struct DurationCase: CustomTestStringConvertible, Sendable {

        let language: String
        let seconds: TimeInterval
        let expected: String

        var testDescription: String { "\(language): \(seconds) s" }

        init(_ language: String, _ seconds: TimeInterval, _ expected: String) {
            self.language = language
            self.seconds = seconds
            self.expected = expected
        }
    }

    @Test("English", arguments: [
        MeasurementCase("en", 0, UnitDuration.seconds, "zero seconds"),
        MeasurementCase("en", 1, UnitLength.kilometers, "one kilometer"),
        MeasurementCase("en", 1, UnitLength.miles, "one mile"),
        MeasurementCase("en", 21, UnitLength.kilometers, "twenty-one kilometers"),
        MeasurementCase("en", 0.5, UnitLength.kilometers, "zero point five kilometers"),
        MeasurementCase("en", 101, UnitLength.kilometers, "one hundred one kilometers"),
        MeasurementCase("en", 14.94, UnitSpeed.milesPerHour, "fourteen point nine miles per hour"),
        MeasurementCase("en", 14.96, UnitSpeed.milesPerHour, "fifteen miles per hour"),
        MeasurementCase("en-GB", 1, UnitLength.kilometers, "one kilometre"),
        MeasurementCase("en-GB", 101, UnitLength.kilometers, "one hundred and one kilometres"),
        MeasurementCase("en-GB", 1001, UnitLength.kilometers, "one thousand and one kilometres"),
        MeasurementCase("en-GB", 1250, UnitLength.kilometers, "one thousand two hundred and fifty kilometres"),
        MeasurementCase("en-GB", 200, UnitLength.kilometers, "two hundred kilometres"),
        MeasurementCase("en-GB", 100.5, UnitLength.kilometers, "one hundred point five kilometres"),
        MeasurementCase("en", 1001, UnitLength.kilometers, "one thousand one kilometers"),
    ])
    func english(_ testCase: MeasurementCase) {
        #expect(format(testCase) == testCase.expected)
    }

    @Test("German", arguments: [
        MeasurementCase("de", 0, UnitDuration.seconds, "null Sekunden"),
        MeasurementCase("de", 1, UnitLength.kilometers, "ein Kilometer"),
        MeasurementCase("de", 1, UnitLength.miles, "eine Meile"),
        MeasurementCase("de", 1, UnitDuration.hours, "eine Stunde"),
        MeasurementCase("de", 1, UnitDuration.minutes, "eine Minute"),
        MeasurementCase("de", 1, UnitDuration.seconds, "eine Sekunde"),
        MeasurementCase("de", 0.96, UnitLength.miles, "eine Meile"),
        MeasurementCase("de", 1.5, UnitLength.miles, "eins Komma fünf Meilen"),
        MeasurementCase("de", 21, UnitLength.miles, "einundzwanzig Meilen"),
        MeasurementCase("de", 31, UnitDuration.minutes, "einunddreißig Minuten"),
        MeasurementCase("de", 101, UnitLength.kilometers, "einhunderteins Kilometer"),
        MeasurementCase("de", 101, UnitLength.miles, "einhunderteins Meilen"),
        MeasurementCase("de", 1001, UnitLength.kilometers, "eintausendeins Kilometer"),
        MeasurementCase("de", 1, UnitSpeed.kilometersPerHour, "ein Kilometer pro Stunde"),
        MeasurementCase("de", 11.5, UnitSpeed.kilometersPerHour, "elf Komma fünf Kilometer pro Stunde"),
    ])
    func german(_ testCase: MeasurementCase) {
        #expect(format(testCase) == testCase.expected)
    }

    @Test("Spanish", arguments: [
        MeasurementCase("es", 0, UnitDuration.seconds, "cero segundos"),
        MeasurementCase("es", 1, UnitLength.kilometers, "un kilómetro"),
        MeasurementCase("es", 1, UnitLength.miles, "una milla"),
        MeasurementCase("es", 1, UnitDuration.hours, "una hora"),
        MeasurementCase("es", 1, UnitDuration.minutes, "un minuto"),
        MeasurementCase("es", 21, UnitLength.kilometers, "veintiún kilómetros"),
        MeasurementCase("es", 21, UnitLength.miles, "veintiuna millas"),
        MeasurementCase("es", 31, UnitLength.kilometers, "treinta y un kilómetros"),
        MeasurementCase("es", 31, UnitLength.miles, "treinta y una millas"),
        MeasurementCase("es", 101, UnitLength.kilometers, "ciento un kilómetros"),
        MeasurementCase("es", 101, UnitLength.miles, "ciento una millas"),
        MeasurementCase("es", 0.5, UnitLength.kilometers, "cero coma cinco kilómetros"),
        MeasurementCase("es", 1.5, UnitLength.kilometers, "uno coma cinco kilómetros"),
        MeasurementCase("es", 1.5, UnitLength.miles, "una coma cinco millas"),
        MeasurementCase("es", 21.5, UnitSpeed.milesPerHour, "veintiuna coma cinco millas por hora"),
        MeasurementCase("es", 21.5, UnitSpeed.kilometersPerHour, "veintiuno coma cinco kilómetros por hora"),
        MeasurementCase("es", 2.1, UnitLength.miles, "dos coma uno millas"),
        MeasurementCase("es", 1, UnitSpeed.milesPerHour, "una milla por hora"),
    ])
    func spanish(_ testCase: MeasurementCase) {
        #expect(format(testCase) == testCase.expected)
    }

    @Test("French", arguments: [
        MeasurementCase("fr", 0, UnitDuration.seconds, "zéro seconde"),
        MeasurementCase("fr", 1, UnitLength.kilometers, "un kilomètre"),
        MeasurementCase("fr", 1, UnitLength.miles, "un mile"),
        MeasurementCase("fr", 1, UnitDuration.hours, "une heure"),
        MeasurementCase("fr", 21, UnitDuration.seconds, "vingt-et-une secondes"),
        MeasurementCase("fr", 21, UnitLength.kilometers, "vingt-et-un kilomètres"),
        MeasurementCase("fr", 71, UnitDuration.seconds, "soixante-et-onze secondes"),
        MeasurementCase("fr", 81, UnitDuration.minutes, "quatre-vingt-une minutes"),
        MeasurementCase("fr", 101, UnitLength.kilometers, "cent un kilomètres"),
        MeasurementCase("fr", 1.5, UnitLength.kilometers, "un virgule cinq kilomètre"),
        MeasurementCase("fr", 1, UnitSpeed.kilometersPerHour, "un kilomètre par heure"),
    ])
    func french(_ testCase: MeasurementCase) {
        #expect(format(testCase) == testCase.expected)
    }

    @Test("Dutch", arguments: [
        MeasurementCase("nl", 0, UnitDuration.seconds, "nul seconden"),
        MeasurementCase("nl", 1, UnitLength.kilometers, "één kilometer"),
        MeasurementCase("nl", 1, UnitDuration.hours, "één uur"),
        MeasurementCase("nl", 1.5, UnitLength.kilometers, "één komma vijf kilometer"),
        MeasurementCase("nl", 21, UnitLength.kilometers, "eenentwintig kilometer"),
        MeasurementCase("nl", 2.5, UnitLength.miles, "twee komma vijf mijl"),
    ])
    func dutch(_ testCase: MeasurementCase) {
        #expect(format(testCase) == testCase.expected)
    }

    @Test("Durations", arguments: [
        DurationCase("en", 327, "five minutes and twenty-seven seconds"),
        DurationCase("en", 3660, "one hour and one minute"),
        DurationCase("en", 3661, "one hour, one minute, and one second"),
        DurationCase("en", 59.6, "one minute"),
        DurationCase("en", 0, "zero seconds"),
        DurationCase("en-GB", 3661, "one hour, one minute and one second"),
        DurationCase("de", 3661, "eine Stunde, eine Minute und eine Sekunde"),
        DurationCase("de", 1281, "einundzwanzig Minuten und einundzwanzig Sekunden"),
        DurationCase("es", 3661, "una hora, un minuto y un segundo"),
        DurationCase("es", 1281, "veintiún minutos y veintiún segundos"),
        DurationCase("fr", 3661, "une heure, une minute et une seconde"),
        DurationCase("fr", 1281, "vingt-et-une minutes et vingt-et-une secondes"),
        DurationCase("nl", 3661, "één uur, één minuut en één seconde"),
    ])
    func durations(_ testCase: DurationCase) {
        let formatter = SpokenMeasurementFormatter(locale: Locale(identifier: testCase.language))
        #expect(formatter.string(from: testCase.seconds) == testCase.expected)
    }

    @Test("No Digits, Soft Hyphens Or Non-Breaking Spaces Remain", arguments: ["en", "en-GB", "de", "es", "fr", "nl"])
    func noDigitsOrSpecialCharacters(language: String) {
        let formatter = SpokenMeasurementFormatter(locale: Locale(identifier: language))
        let texts = (0...130).map { formatter.string(from: Measurement(value: Double($0) / 4, unit: UnitLength.kilometers)) }
            + stride(from: 0, through: 7200, by: 37).map { formatter.string(from: TimeInterval($0)) }
        for text in texts {
            #expect(!text.contains { $0.isNumber || ["\u{AD}", "\u{A0}", "\u{202F}"].contains($0) }, "\(text)")
        }
    }

    private func format(_ testCase: MeasurementCase) -> String {
        let formatter = SpokenMeasurementFormatter(locale: Locale(identifier: testCase.language))
        return switch testCase.unit {
        case let unit as UnitLength: formatter.string(from: Measurement(value: testCase.value, unit: unit))
        case let unit as UnitSpeed: formatter.string(from: Measurement(value: testCase.value, unit: unit))
        case let unit as UnitDuration: formatter.string(from: Measurement(value: testCase.value, unit: unit))
        default: ""
        }
    }
}
