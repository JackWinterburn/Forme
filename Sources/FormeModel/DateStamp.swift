import Foundation

/// A day, or a moment in one, as it's written down: the same day wherever it's read. It has no time zone, because "3 March" in a
/// document means 3 March to everyone who opens it.
public struct DateStamp: Hashable, Sendable {
    public private(set) var year: Int, month: Int, day: Int
    /// Minutes since midnight, if there's a time as well.
    public private(set) var minutes: Int?

    /// Nil for a day there isn't, such as 30 February.
    public init?(year: Int, month: Int, day: Int, minutes: Int? = nil) {
        guard 1...9999 ~= year, 1...12 ~= month, 1...31 ~= day, let date = Self.calendar.date(from: DateComponents(year: year, month: month, day: day)), Self.calendar.component(.day, from: date) == day else { return nil }
        if let minutes, !(0..<1440 ~= minutes) { return nil }
        (self.year, self.month, self.day, self.minutes) = (year, month, day, minutes)
    }

    public init(_ date: Date, hasTime: Bool = false, in zone: TimeZone = .current) {
        let parts = Self.gregorian(zone).dateComponents([.year, .month, .day, .hour, .minute], from: date)
        (year, month, day) = (parts.year ?? 2000, parts.month ?? 1, parts.day ?? 1)
        minutes = hasTime ? (parts.hour ?? 0) * 60 + (parts.minute ?? 0) : nil
    }

    /// `2027-01-05`, or `2027-01-05T14:30`.
    public init?(_ stored: String) {
        guard let match = stored.wholeMatch(of: /(\d{4})-(\d{2})-(\d{2})(?:T(\d{2}):(\d{2}))?/) else { return nil }
        var minutes: Int?
        if let hour = match.4.flatMap({ Int($0) }), let minute = match.5.flatMap({ Int($0) }) {
            guard hour < 24, minute < 60 else { return nil }
            minutes = hour * 60 + minute
        }
        self.init(year: Int(match.1)!, month: Int(match.2)!, day: Int(match.3)!, minutes: minutes)
    }

    public var stored: String {
        func digits(_ number: Int, _ count: Int = 2) -> String { String(repeating: "0", count: max(count - String(number).count, 0)) + String(number) }
        return "\(digits(year, 4))-\(digits(month))-\(digits(day))" + (minutes.map { "T\(digits($0 / 60)):\(digits($0 % 60))" } ?? "")
    }

    private static let calendar = gregorian(.gmt)
    private static func gregorian(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    /// For showing in a picker. Without a time it's noon, clear of the hour that goes missing in spring.
    public func date(in zone: TimeZone = .current) -> Date {
        let minutes = minutes ?? 720
        return Self.gregorian(zone).date(from: DateComponents(year: year, month: month, day: day, hour: minutes / 60, minute: minutes % 60)) ?? .now
    }

    /// As it's put in the text, such as "5 January 2027".
    public func words(_ locale: Locale = .current) -> String {
        let style = style(locale).day().month(.wide).year()
        return date(in: .gmt).formatted(minutes == nil ? style : style.hour().minute())
    }

    /// Such as "5 Jan 2027".
    public func short(_ locale: Locale = .current, weekday: Bool = false) -> String {
        let style = style(locale).day().month(.abbreviated).year()
        return date(in: .gmt).formatted(weekday ? style.weekday(.abbreviated) : style)
    }

    func weekday(_ locale: Locale) -> String { date(in: .gmt).formatted(style(locale).weekday(.wide)) }

    private func style(_ locale: Locale) -> Date.FormatStyle {
        var calendar = locale.calendar
        calendar.timeZone = .gmt
        return Date.FormatStyle(locale: locale, calendar: calendar, timeZone: .gmt)
    }

    public func adding(days: Int) -> DateStamp { DateStamp(Self.calendar.date(byAdding: .day, value: days, to: date(in: .gmt)) ?? date(in: .gmt), in: .gmt) }
    /// 1 for Sunday.
    public var weekday: Int { Self.calendar.component(.weekday, from: date(in: .gmt)) }
}

extension TextStyle {
    /// Words that are a date. A style and not a link, so that a version that doesn't know it shows the words as they are.
    public static func date(_ stamp: DateStamp) -> TextStyle { TextStyle(rawValue: "date:\(stamp.stored)") }

    public var date: DateStamp? { isDate ? DateStamp(String(rawValue.dropFirst(5))) : nil }
    var isDate: Bool { rawValue.hasPrefix("date:") }
}

extension Set<TextStyle> {
    public var date: DateStamp? { lazy.compactMap(\.date).first }
    /// What's typed beside a date isn't part of it.
    public var withoutDate: Set<TextStyle> { contains(where: \.isDate) ? filter { !$0.isDate } : self }
}

// MARK: - Reading what's typed

/// A date someone might mean.
public struct DateSuggestion: Hashable, Sendable {
    public var title: String
    /// The date it comes to, or for a date in full its day of the week.
    public var detail: String
    public var stamp: DateStamp
}

/// Makes dates of words such as "tomorrow", "next friday" and "3 March".
public struct DateReader {
    private let locale: Locale
    private let today: DateStamp
    private let now: DateStamp
    private let firstWeekday: Int
    /// In English and in the person's own language, as either might be typed.
    private let months: [[String]]
    private let weekdays: [[String]]
    private let dayComesFirst: Bool

    public init(now: Date = .now, locale: Locale = .current, zone: TimeZone = .current) {
        self.locale = locale
        today = DateStamp(now, in: zone)
        self.now = DateStamp(now, hasTime: true, in: zone)
        firstWeekday = locale.calendar.firstWeekday
        func names(_ locale: Locale) -> ([String], [String]) {
            var calendar = Calendar(identifier: .gregorian)
            calendar.locale = locale
            return (calendar.standaloneMonthSymbols, calendar.standaloneWeekdaySymbols)
        }
        let english = names(Locale(identifier: "en_GB")), own = names(locale)
        months = zip(english.0, own.0).map { $0 == $1 ? [$0] : [$0, $1] }
        weekdays = zip(english.1, own.1).map { $0 == $1 ? [$0] : [$0, $1] }
        let order = DateFormatter.dateFormat(fromTemplate: "dM", options: 0, locale: locale) ?? "dM"
        dayComesFirst = (order.firstIndex(of: "d") ?? order.startIndex) < (order.firstIndex(of: "M") ?? order.endIndex)
    }

    /// The likeliest first, and none if it can't be a date.
    public func suggestions(for typed: String) -> [DateSuggestion] {
        let typed = Self.plain(typed).split(whereSeparator: { $0.isWhitespace || $0 == "," }).joined(separator: " ")
        var result = phrases.filter { typed.isEmpty ? $0.isUsual : Self.plain($0.words).hasPrefix(typed) }.map(\.suggestion)
        if !typed.isEmpty {
            result += written(typed).map { DateSuggestion(title: $0.words(locale), detail: $0.weekday(locale), stamp: $0) }
        }
        var seen: Set<DateSuggestion> = []
        return Array(result.filter { seen.insert($0).inserted }.prefix(6))
    }

    private static func plain(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    // MARK: Words

    private var phrases: [(words: String, isUsual: Bool, suggestion: DateSuggestion)] {
        func day(_ title: String, _ stamp: DateStamp, isUsual: Bool = false) -> (String, Bool, DateSuggestion) {
            (title, isUsual, DateSuggestion(title: title, detail: stamp.minutes == nil ? stamp.short(locale, weekday: isUsual) : stamp.words(locale), stamp: stamp))
        }
        var result = [day("Today", today, isUsual: true), day("Tomorrow", today.adding(days: 1), isUsual: true), day("Yesterday", today.adding(days: -1), isUsual: true), day("Now", now, isUsual: true)]
        /// How far on from today a day of the week next comes round, never today itself.
        func ahead(_ weekday: Int) -> Int { (weekday - today.weekday + 6) % 7 + 1 }
        let intoWeek = (today.weekday - firstWeekday + 7) % 7
        let days = weekdays.indices.sorted { ahead($0 + 1) < ahead($1 + 1) }
        for index in days { for name in weekdays[index] { result.append(day(name.prefix(1).uppercased() + name.dropFirst(), today.adding(days: ahead(index + 1)))) } }
        // Next Friday is the one in next week, even if this week's is still to come.
        for index in days { result.append(day("Next \(weekdays[index][0])", today.adding(days: 7 - intoWeek + (index + 1 - firstWeekday + 7) % 7))) }
        for index in days { result.append(day("Last \(weekdays[index][0])", today.adding(days: ahead(index + 1) == 7 ? -7 : ahead(index + 1) - 7))) }
        return result
    }

    // MARK: Dates in full

    private func written(_ typed: String) -> [DateStamp] {
        if let match = typed.wholeMatch(of: /(\d{4})-(\d{1,2})(?:-(\d{1,2}))?/) {
            return [DateStamp(year: Int(match.1)!, month: Int(match.2)!, day: match.3.map { Int($0)! } ?? 1)].compactMap(\.self)
        }
        if let match = typed.wholeMatch(of: /(\d{1,2})[\/.](\d{1,2})(?:[\/.](\d{0,4}))?/) {
            let first = Int(match.1)!, second = Int(match.2)!, year = match.3.map(String.init) ?? ""
            let ways = [(first, second), (second, first)]
            for (day, month) in dayComesFirst ? ways : ways.reversed() where 1...12 ~= month {
                let found = dates(day, month, year)
                if !found.isEmpty { return found }
            }
            return []
        }
        var parts = typed.split(separator: " ").map(String.init).filter { $0 != "of" && $0 != "the" }
        guard !parts.isEmpty, parts.count <= 3 else { return [] }
        let hasDayFirst = parts[0].first?.isNumber == true
        func day(_ part: String) -> Int? { part.wholeMatch(of: /(\d{1,2})(?:s|st|n|nd|r|rd|t|th|\.)?/).flatMap { Int($0.1) }.flatMap { 1...31 ~= $0 ? $0 : nil } }
        let year = parts.count == 3 ? parts.removeLast() : ""
        guard year.allSatisfy(\.isNumber) else { return [] }
        if parts.count == 1, hasDayFirst {
            // Only a day so far, so the next time there is one.
            guard let day = day(parts[0]) else { return [] }
            return (0..<4).lazy.compactMap { ahead -> DateStamp? in
                let month = today.month - 1 + ahead
                return DateStamp(year: today.year + month / 12, month: month % 12 + 1, day: day)
            }.first { isLater($0) }.map { [$0] } ?? []
        }
        let name = hasDayFirst ? parts[1] : parts[0], number = hasDayFirst ? parts[0] : parts.count > 1 ? parts[1] : "1"
        guard let day = day(number), name.first?.isLetter == true else { return [] }
        let found = months.indices.filter { index in months[index].contains { Self.plain($0).hasPrefix(name) } }
        return found.flatMap { month in found.count > 1 ? Array(dates(day, month + 1, year).prefix(1)) : dates(day, month + 1, year) }
    }

    private func isLater(_ stamp: DateStamp) -> Bool { stamp.stored >= today.stored }

    /// The next one, then the last, as people write about both. Or those in the year begun.
    private func dates(_ day: Int, _ month: Int, _ year: String) -> [DateStamp] {
        if year.count == 4 { return [DateStamp(year: Int(year)!, month: month, day: day)].compactMap(\.self) }
        let years = Array(today.year...(today.year + 10)) + [today.year - 1, today.year - 2, today.year - 3, today.year - 4]
        if !year.isEmpty {
            return years.filter { String($0).hasPrefix(year) || (year.count == 2 && String($0).hasSuffix(year)) }.compactMap { DateStamp(year: $0, month: month, day: day) }.prefix(2).map(\.self)
        }
        let all = years.compactMap { DateStamp(year: $0, month: month, day: day) }
        return [all.first(where: isLater), all.filter { !isLater($0) }.max { $0.stored < $1.stored }].compactMap(\.self)
    }
}
