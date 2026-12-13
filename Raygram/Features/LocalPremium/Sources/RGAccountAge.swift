import Foundation

/// Estimated Telegram account creation date from the user's id.
///
/// Telegram hands out ids in chronological order. The anchor points below come from published
/// registration milestones and from verified signup ids; between two anchors the date is
/// interpolated, past the last one the recent growth rate is extrapolated.
public enum RGAccountAge {
    private static let monthlyMilestones: [(id: Int64, year: Int, month: Int)] = [
        (1, 2013, 8),
        (500_000, 2013, 10),
        (7_500_000, 2013, 12),
        (15_000_000, 2014, 2),
        (35_000_000, 2014, 3),
        (45_000_000, 2014, 5),
        (55_000_000, 2014, 8),
        (65_000_000, 2014, 10),
        (75_000_000, 2014, 12),
        (100_000_000, 2015, 3),
        (115_000_000, 2015, 6),
        (130_000_000, 2015, 9),
        (150_000_000, 2015, 12),
        (180_000_000, 2016, 4),
        (225_000_000, 2016, 6),
        (280_000_000, 2016, 9),
        (300_000_000, 2016, 12),
        (340_000_000, 2017, 2),
        (370_000_000, 2017, 4),
        (400_000_000, 2017, 7),
        (460_000_000, 2017, 10),
        (510_000_000, 2017, 12),
        (570_000_000, 2018, 3),
        (640_000_000, 2018, 7),
        (710_000_000, 2018, 10),
        (760_000_000, 2018, 12),
        (830_000_000, 2019, 4),
        (890_000_000, 2019, 7),
        (960_000_000, 2019, 10),
        (1_050_000_000, 2019, 12),
        (1_180_000_000, 2020, 4),
        (1_300_000_000, 2020, 7),
        (1_430_000_000, 2020, 10),
        (1_540_000_000, 2020, 12),
        (1_680_000_000, 2021, 2),
        (1_800_000_000, 2021, 5),
        (1_950_000_000, 2021, 8),
        (2_140_000_000, 2021, 11),
        (5_000_000_000, 2021, 12),
        (5_150_000_000, 2022, 2),
        (5_300_000_000, 2022, 5),
        (5_500_000_000, 2022, 7),
        (5_700_000_000, 2022, 10),
        (5_850_000_000, 2022, 12),
        (6_050_000_000, 2023, 4),
        (6_250_000_000, 2023, 6),
        (6_500_000_000, 2023, 9),
        (6_750_000_000, 2023, 12),
        (7_000_000_000, 2024, 3),
        (7_150_000_000, 2024, 5),
        (7_300_000_000, 2024, 6),
        (7_400_000_000, 2024, 7),
        (7_550_000_000, 2024, 9),
        (7_700_000_000, 2024, 11),
        (7_800_000_000, 2024, 12),
        (8_000_000_000, 2025, 3),
        (8_200_000_000, 2025, 6),
        (8_350_000_000, 2025, 8),
        (8_560_000_000, 2025, 11),
        (8_630_000_000, 2026, 1),
        (8_700_000_000, 2026, 3),
        (8_770_000_000, 2026, 5),
        (8_840_000_000, 2026, 8),
        (8_880_000_000, 2026, 9),
        (8_920_000_000, 2026, 10),
        (8_960_000_000, 2026, 11)
    ]

    private static let milestones: [(id: Int64, date: Date)] = {
        let dates = monthlyMilestones.map { (id: $0.id, date: date(year: $0.year, month: $0.month)) }
        // The owner dates this bot to late November. Use November 25 as an approximate anchor.
        return dates + [(id: 9_078_539_953, date: date(year: 2026, month: 11, day: 25))]
    }()

    private static func date(year: Int, month: Int, day: Int = 1) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        return Calendar(identifier: .gregorian).date(from: components) ?? Date()
    }

    public static func estimateDate(userId: Int64) -> Date? {
        guard userId > 0, milestones.count >= 2 else {
            return nil
        }
        if userId <= milestones[0].id {
            return milestones[0].date
        }
        // The id space jumped from 32-bit to 64-bit in December 2021.
        if userId >= 2_140_000_000 && userId < 5_000_000_000 {
            let from = date(year: 2021, month: 11).timeIntervalSince1970
            let to = date(year: 2021, month: 12).timeIntervalSince1970
            let fraction = Double(userId - 2_140_000_000) / Double(5_000_000_000 - 2_140_000_000)
            return Date(timeIntervalSince1970: from + fraction * (to - from))
        }
        for index in 0 ..< (milestones.count - 1) {
            let first = milestones[index]
            let second = milestones[index + 1]
            if userId >= first.id && userId <= second.id {
                let from = first.date.timeIntervalSince1970
                let to = second.date.timeIntervalSince1970
                let fraction = Double(userId - first.id) / Double(second.id - first.id)
                return Date(timeIntervalSince1970: from + fraction * (to - from))
            }
        }
        let last = milestones[milestones.count - 1]
        let extraIds = Double(userId - last.id)
        let extraSeconds = (extraIds / 35_000_000.0) * (30.44 * 86400.0)
        return last.date.addingTimeInterval(extraSeconds)
    }

    /// The row's value: «август 2013 (12 г. 3 мес.)» in the app's language.
    public static func value(userId: Int64, languageCode: String) -> String? {
        let now = Date()
        guard let savedAt = estimateDate(userId: userId), savedAt <= now else {
            return nil
        }
        let locale = Locale(identifier: languageCode)

        let monthFormatter = DateFormatter()
        monthFormatter.locale = locale
        monthFormatter.setLocalizedDateFormatFromTemplate("LLLL yyyy")
        let monthAndYear = monthFormatter.string(from: savedAt)

        let ageFormatter = DateComponentsFormatter()
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        ageFormatter.calendar = calendar
        ageFormatter.allowedUnits = [.year, .month]
        ageFormatter.maximumUnitCount = 2
        ageFormatter.unitsStyle = .abbreviated
        let age = ageFormatter.string(from: savedAt, to: now)

        if let age = age, !age.isEmpty {
            return "\(monthAndYear) (\(age))"
        }
        return monthAndYear
    }
}
