import AppKit
import Foundation

/// Evaluates natural-language and `@`-command date interval calculations.
nonisolated enum DateCalculator {
	enum Unit: String, CaseIterable {
		case seconds
		case minutes
		case hours
		case days
		case weeks
		case months
		case years
		case centuries
		case millennia
		case kin
		case uinal
		case tun
		case katun
		case baktun
		case pictun

		var isSubDay: Bool {
			switch self {
			case .seconds, .minutes, .hours: return true
			default: return false
			}
		}

		var singularName: String {
			switch self {
			case .seconds: return "second"
			case .minutes: return "minute"
			case .hours: return "hour"
			case .days: return "day"
			case .weeks: return "week"
			case .months: return "month"
			case .years: return "year"
			case .centuries: return "century"
			case .millennia: return "millennium"
			case .kin: return "kin"
			case .uinal: return "uinal"
			case .tun: return "tun"
			case .katun: return "katun"
			case .baktun: return "baktun"
			case .pictun: return "pictun"
			}
		}

		var pluralName: String {
			switch self {
			case .seconds: return "seconds"
			case .minutes: return "minutes"
			case .hours: return "hours"
			case .days: return "days"
			case .weeks: return "weeks"
			case .months: return "months"
			case .years: return "years"
			case .centuries: return "centuries"
			case .millennia: return "millennia"
			case .kin: return "kins"
			case .uinal: return "uinals"
			case .tun: return "tuns"
			case .katun: return "katuns"
			case .baktun: return "baktuns"
			case .pictun: return "pictuns"
			}
		}

		static func parse(_ token: String) -> Unit? {
			switch token.lowercased() {
			case "sec", "secs", "second", "seconds": return .seconds
			case "min", "mins", "minute", "minutes": return .minutes
			case "hour", "hours", "hr", "hrs": return .hours
			case "day", "days": return .days
			case "week", "weeks": return .weeks
			case "month", "months": return .months
			case "year", "years", "yr", "yrs": return .years
			case "cent", "century", "centuries": return .centuries
			case "mill", "millennium", "millennia", "millenniums": return .millennia
			case "kin", "kins", "kʼin": return .kin
			case "uinal", "uinals", "winal", "winals": return .uinal
			case "tun", "tuns": return .tun
			case "katun", "katuns", "kʼatun": return .katun
			case "baktun", "baktuns", "bʼakʼtun": return .baktun
			case "pictun", "pictuns", "piktun", "piktuns": return .pictun
			default: return nil
			}
		}
	}

	enum Direction {
		case since
		case until
		case auto
	}

	struct Result: Equatable {
		let unit: Unit
		let numericText: String
		let title: String
		let detail: String
		let expression: String
	}

	/// Evaluates natural-language queries such as `days since 21st September`, `weeks since 12th of April`,
	/// `days since June 2 2023`, `days until 25 December`, or `days between 2023-06-02 and 2026-12-15`.
	static func evaluateNaturalQuery(
		_ input: String,
		now: Date = Date(),
		calendar: Calendar = .current,
		locale: Locale = .current
	) -> Result? {
		var trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmed.hasSuffix("=") {
			trimmed = String(trimmed.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
		}
		guard !trimmed.isEmpty else { return nil }

		let parts = trimmed.split(maxSplits: 2, whereSeparator: \.isWhitespace).map(String.init)
		guard parts.count >= 3, let unit = Unit.parse(parts[0]) else { return nil }
		let prep = parts[1].lowercased()
		let rest = parts[2].trimmingCharacters(in: .whitespacesAndNewlines)
		guard !rest.isEmpty else { return nil }

		switch prep {
		case "since":
			guard let target = parseDate(rest, referenceDate: now, direction: .since, calendar: calendar) else { return nil }
			return formatResult(unit: unit, from: target, to: now, expression: trimmed, calendar: calendar, locale: locale)
		case "until", "till", "to":
			guard let target = parseDate(rest, referenceDate: now, direction: .until, calendar: calendar) else { return nil }
			return formatResult(unit: unit, from: now, to: target, expression: trimmed, calendar: calendar, locale: locale)
		case "between":
			guard let (first, second) = splitRange(rest, separator: " and ") else { return nil }
			guard let d1 = parseDate(first, referenceDate: now, direction: .auto, calendar: calendar),
				  let d2 = parseDate(second, referenceDate: now, direction: .auto, calendar: calendar) else { return nil }
			return formatResult(unit: unit, from: d1, to: d2, expression: trimmed, calendar: calendar, locale: locale)
		case "from":
			guard let (first, second) = splitRange(rest, separator: " to ") else { return nil }
			guard let d1 = parseDate(first, referenceDate: now, direction: .auto, calendar: calendar),
				  let d2 = parseDate(second, referenceDate: now, direction: .auto, calendar: calendar) else { return nil }
			return formatResult(unit: unit, from: d1, to: d2, expression: trimmed, calendar: calendar, locale: locale)
		default:
			return nil
		}
	}

	/// Evaluates `@`-command queries such as `@days 21st September`, `@weeks since 12th of April`,
	/// `@years until 2030-01-01`, `@baktun 2012-12-21`, or `@days 2023-06-02 to 2026-12-15`.
	static func evaluateCommand(
		unit: Unit,
		argument: String,
		now: Date = Date(),
		calendar: Calendar = .current,
		locale: Locale = .current
	) -> Result? {
		var trimmed = argument.trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmed.hasSuffix("=") {
			trimmed = String(trimmed.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
		}
		guard !trimmed.isEmpty else { return nil }

		let parts = trimmed.split(maxSplits: 1, whereSeparator: \.isWhitespace).map(String.init)
		let firstWord = parts[0].lowercased()
		if parts.count == 2 {
			let rest = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
			switch firstWord {
			case "since":
				guard let target = parseDate(rest, referenceDate: now, direction: .since, calendar: calendar) else { return nil }
				return formatResult(unit: unit, from: target, to: now, expression: "@\(unit.rawValue) \(trimmed)", calendar: calendar, locale: locale)
			case "until", "till", "to":
				guard let target = parseDate(rest, referenceDate: now, direction: .until, calendar: calendar) else { return nil }
				return formatResult(unit: unit, from: now, to: target, expression: "@\(unit.rawValue) \(trimmed)", calendar: calendar, locale: locale)
			case "between":
				guard let (a, b) = splitRange(rest, separator: " and "),
					  let d1 = parseDate(a, referenceDate: now, direction: .auto, calendar: calendar),
					  let d2 = parseDate(b, referenceDate: now, direction: .auto, calendar: calendar) else { return nil }
				return formatResult(unit: unit, from: d1, to: d2, expression: "@\(unit.rawValue) \(trimmed)", calendar: calendar, locale: locale)
			case "from":
				guard let (a, b) = splitRange(rest, separator: " to "),
					  let d1 = parseDate(a, referenceDate: now, direction: .auto, calendar: calendar),
					  let d2 = parseDate(b, referenceDate: now, direction: .auto, calendar: calendar) else { return nil }
				return formatResult(unit: unit, from: d1, to: d2, expression: "@\(unit.rawValue) \(trimmed)", calendar: calendar, locale: locale)
			default:
				break
			}
		}

		if let (a, b) = splitRange(trimmed, separator: " to ") ?? splitRange(trimmed, separator: " and "),
		   let d1 = parseDate(a, referenceDate: now, direction: .auto, calendar: calendar),
		   let d2 = parseDate(b, referenceDate: now, direction: .auto, calendar: calendar) {
			return formatResult(unit: unit, from: d1, to: d2, expression: "@\(unit.rawValue) \(trimmed)", calendar: calendar, locale: locale)
		}

		guard let target = parseDate(trimmed, referenceDate: now, direction: .auto, calendar: calendar) else { return nil }
		if unit.isSubDay {
			if target <= now {
				return formatResult(unit: unit, from: target, to: now, expression: "@\(unit.rawValue) \(trimmed)", calendar: calendar, locale: locale)
			}
			return formatResult(unit: unit, from: now, to: target, expression: "@\(unit.rawValue) \(trimmed)", calendar: calendar, locale: locale)
		}
		let todayStart = calendar.startOfDay(for: now)
		let targetStart = calendar.startOfDay(for: target)
		if targetStart <= todayStart {
			return formatResult(unit: unit, from: target, to: now, expression: "@\(unit.rawValue) \(trimmed)", calendar: calendar, locale: locale)
		}
		return formatResult(unit: unit, from: now, to: target, expression: "@\(unit.rawValue) \(trimmed)", calendar: calendar, locale: locale)
	}

	private static func splitRange(_ input: String, separator: String) -> (String, String)? {
		guard let range = input.range(of: separator, options: [.caseInsensitive]) else { return nil }
		let left = input[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
		let right = input[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
		guard !left.isEmpty, !right.isEmpty else { return nil }
		return (left, right)
	}

	// MARK: - Date Parsing

	private static let monthLookup: [String: Int] = [
		"jan": 1, "january": 1,
		"feb": 2, "february": 2,
		"mar": 3, "march": 3,
		"apr": 4, "april": 4,
		"may": 5,
		"jun": 6, "june": 6,
		"jul": 7, "july": 7,
		"aug": 8, "august": 8,
		"sep": 9, "sept": 9, "september": 9,
		"oct": 10, "october": 10,
		"nov": 11, "november": 11,
		"dec": 12, "december": 12
	]

	static func parseDate(
		_ raw: String,
		referenceDate: Date,
		direction: Direction,
		calendar: Calendar = .current
	) -> Date? {
		parseDate(raw, referenceDate: referenceDate, direction: direction, calendar: calendar, allowTimeZoneSuffix: true)
	}

	private static func parseDate(
		_ raw: String,
		referenceDate: Date,
		direction: Direction,
		calendar: Calendar,
		allowTimeZoneSuffix: Bool
	) -> Date? {
		let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !cleaned.isEmpty else { return nil }

		// Timezone-qualified expressions: "12:00 UTC", "13:30 in Berlin", "noon New York", "xmas in Tokyo"
		if allowTimeZoneSuffix, let (datePart, tz) = TimeZoneResolver.splitTrailingTimeZone(cleaned) {
			var tzCalendar = calendar
			tzCalendar.timeZone = tz
			if let resolved = parseDate(
				datePart,
				referenceDate: referenceDate,
				direction: direction,
				calendar: tzCalendar,
				allowTimeZoneSuffix: false
			) {
				return resolved
			}
		}

		// Standalone clock time in the active calendar's timezone (e.g. "12:00", "13:30", "5:30 pm")
		if let clock = TimeZoneResolver.parseClockTime(cleaned) {
			return resolveClockTime(clock, referenceDate: referenceDate, direction: direction, calendar: calendar)
		}

		// Date + clock time (e.g. "2026-12-25 12:00", "yesterday 18:30", "xmas 09:00")
		if let combined = parseDateWithClockTime(cleaned, referenceDate: referenceDate, direction: direction, calendar: calendar) {
			return combined
		}

		let lower = cleaned.lowercased()

		let today = calendar.startOfDay(for: referenceDate)
		switch lower {
		case "now": return referenceDate
		case "today": return today
		case "yesterday": return calendar.date(byAdding: .day, value: -1, to: today)
		case "tomorrow": return calendar.date(byAdding: .day, value: 1, to: today)
		case "midnight":
			switch direction {
			case .until:
				return calendar.date(byAdding: .day, value: 1, to: today)
			case .since, .auto:
				return today
			}
		case "noon", "midday":
			guard let todayNoon = calendar.date(byAdding: .hour, value: 12, to: today) else { return nil }
			switch direction {
			case .since:
				return todayNoon > referenceDate ? calendar.date(byAdding: .day, value: -1, to: todayNoon) : todayNoon
			case .until:
				return todayNoon < referenceDate ? calendar.date(byAdding: .day, value: 1, to: todayNoon) : todayNoon
			case .auto:
				return todayNoon
			}
		default: break
		}

		// Named holidays, astronomical events, historical epochs, and weekdays
		if let named = parseNamedDate(lower, referenceDate: referenceDate, today: today, direction: direction, calendar: calendar) {
			return named
		}

		// ISO YYYY-MM-DD or YYYY/MM/DD
		if let isoDate = parseISODate(cleaned, calendar: calendar) {
			return isoDate
		}

		// European DD.MM.YYYY
		if let dotDate = parseDottedDate(cleaned, calendar: calendar) {
			return dotDate
		}

		// Bare 4-digit year (e.g. 2000, 1969, 1066)
		if cleaned.count == 4, cleaned.allSatisfy(\.isNumber), let year = Int(cleaned), (1...9999).contains(year) {
			return makeValidDate(year: year, month: 1, day: 1, calendar: calendar)
		}

		// Natural language tokens: "21st September", "12th of April", "June 2 2023", "June 2nd, 2023", "21 Sep 2024"
		let tokens = cleaned
			.replacingOccurrences(of: ",", with: " ")
			.split(whereSeparator: \.isWhitespace)
			.map(String.init)
			.filter { $0.lowercased() != "of" && $0.lowercased() != "the" }

		guard (2...3).contains(tokens.count) else { return nil }

		var month: Int?
		var day: Int?
		var year: Int?

		if let m = monthLookup[tokens[0].lowercased()], let d = parseDayToken(tokens[1]) {
			month = m
			day = d
			if tokens.count == 3 {
				guard let y = parseYearToken(tokens[2]) else { return nil }
				year = y
			}
		} else if let d = parseDayToken(tokens[0]), let m = monthLookup[tokens[1].lowercased()] {
			day = d
			month = m
			if tokens.count == 3 {
				guard let y = parseYearToken(tokens[2]) else { return nil }
				year = y
			}
		}

		guard let resolvedMonth = month, let resolvedDay = day else { return nil }

		if let explicitYear = year {
			return makeValidDate(year: explicitYear, month: resolvedMonth, day: resolvedDay, calendar: calendar)
		}

		let currentYear = calendar.component(.year, from: today)
		return resolveAnnualDate(
			month: resolvedMonth,
			day: resolvedDay,
			currentYear: currentYear,
			today: today,
			direction: direction,
			calendar: calendar
		)
	}

	private static func resolveAnnualDate(
		month: Int,
		day: Int,
		currentYear: Int,
		today: Date,
		direction: Direction,
		calendar: Calendar
	) -> Date? {
		if let thisYearDate = makeValidDate(year: currentYear, month: month, day: day, calendar: calendar) {
			switch direction {
			case .since:
				if thisYearDate > today {
					return findValidAnnualDate(month: month, day: day, startYear: currentYear - 1, step: -1, calendar: calendar)
				}
				return thisYearDate
			case .until:
				if thisYearDate < today {
					return findValidAnnualDate(month: month, day: day, startYear: currentYear + 1, step: 1, calendar: calendar)
				}
				return thisYearDate
			case .auto:
				return thisYearDate
			}
		}

		// Handle leap day (Feb 29) in a non-leap year.
		switch direction {
		case .since:
			return findValidAnnualDate(month: month, day: day, startYear: currentYear - 1, step: -1, calendar: calendar)
		case .until, .auto:
			return findValidAnnualDate(month: month, day: day, startYear: currentYear + 1, step: 1, calendar: calendar)
		}
	}

	private static func findValidAnnualDate(
		month: Int,
		day: Int,
		startYear: Int,
		step: Int,
		calendar: Calendar
	) -> Date? {
		for offset in 0..<8 {
			let candidateYear = startYear + (offset * step)
			if let date = makeValidDate(year: candidateYear, month: month, day: day, calendar: calendar) {
				return date
			}
		}
		return nil
	}

	private static func parseNamedDate(
		_ lower: String,
		referenceDate: Date,
		today: Date,
		direction: Direction,
		calendar: Calendar
	) -> Date? {
		let normalised = lower
			.replacingOccurrences(of: "’", with: "'")
			.replacingOccurrences(of: "‘", with: "'")
			.split(whereSeparator: \.isWhitespace)
			.joined(separator: " ")

		// Fixed historical / computing epochs (exact dates, no year rolling).
		switch normalised {
		case "unix epoch", "epoch":
			return makeValidDate(year: 1970, month: 1, day: 1, calendar: calendar)
		case "y2k":
			return makeValidDate(year: 2000, month: 1, day: 1, calendar: calendar)
		case "moon landing", "apollo 11":
			return makeValidDate(year: 1969, month: 7, day: 20, calendar: calendar)
		case "mayan calendar", "baktun 13":
			return makeValidDate(year: 2012, month: 12, day: 21, calendar: calendar)
		default:
			break
		}

		// Weekdays (e.g. "friday", "mon").
		let weekdayLookup: [String: Int] = [
			"sunday": 1, "sun": 1,
			"monday": 2, "mon": 2,
			"tuesday": 3, "tue": 3, "tues": 3,
			"wednesday": 4, "wed": 4,
			"thursday": 5, "thu": 5, "thur": 5, "thurs": 5,
			"friday": 6, "fri": 6,
			"saturday": 7, "sat": 7
		]
		if let targetWeekday = weekdayLookup[normalised] {
			let currentWeekday = calendar.component(.weekday, from: today)
			let delta: Int
			switch direction {
			case .since:
				delta = -((currentWeekday - targetWeekday + 7) % 7)
			case .until, .auto:
				delta = (targetWeekday - currentWeekday + 7) % 7
			}
			return calendar.date(byAdding: .day, value: delta, to: today)
		}

		// Optional trailing 4-digit year, e.g. "xmas 2027" or "easter 2028".
		var nameKey = normalised
		var explicitYear: Int?
		let words = normalised.split(separator: " ").map(String.init)
		if words.count >= 2, let last = words.last, last.count == 4, last.allSatisfy(\.isNumber),
		   let y = Int(last), (1...9999).contains(y) {
			explicitYear = y
			nameKey = words.dropLast().joined(separator: " ")
		}

		let currentYear = calendar.component(.year, from: today)

		// Moveable holidays (Easter, Good Friday, Easter Monday, US Thanksgiving).
		if let moveable = resolveMoveableHoliday(
			nameKey,
			explicitYear: explicitYear,
			currentYear: currentYear,
			today: today,
			direction: direction,
			calendar: calendar
		) {
			return moveable
		}

		// Fixed annual holidays & seasonal events.
		let annualLookup: [String: (month: Int, day: Int)] = [
			"new year": (1, 1),
			"new years": (1, 1),
			"new year's": (1, 1),
			"new years day": (1, 1),
			"new year's day": (1, 1),
			"valentine": (2, 14),
			"valentines": (2, 14),
			"valentine's": (2, 14),
			"valentines day": (2, 14),
			"valentine's day": (2, 14),
			"pi day": (3, 14),
			"st patrick": (3, 17),
			"st patricks": (3, 17),
			"st patrick's": (3, 17),
			"st patricks day": (3, 17),
			"st patrick's day": (3, 17),
			"saint patrick's day": (3, 17),
			"april fools": (4, 1),
			"april fool's": (4, 1),
			"april fools day": (4, 1),
			"april fool's day": (4, 1),
			"earth day": (4, 22),
			"may day": (5, 1),
			"star wars day": (5, 4),
			"syttende mai": (5, 17),
			"constitution day": (5, 17),
			"midsummer": (6, 21),
			"summer solstice": (6, 21),
			"independence day": (7, 4),
			"halloween": (10, 31),
			"all hallows eve": (10, 31),
			"guy fawkes": (11, 5),
			"bonfire night": (11, 5),
			"winter solstice": (12, 21),
			"yule": (12, 21),
			"xmas eve": (12, 24),
			"christmas eve": (12, 24),
			"julaften": (12, 24),
			"xmas": (12, 25),
			"christmas": (12, 25),
			"christmas day": (12, 25),
			"boxing day": (12, 26),
			"nye": (12, 31),
			"new years eve": (12, 31),
			"new year's eve": (12, 31)
		]

		guard let (month, day) = annualLookup[nameKey] else { return nil }
		if let explicitYear {
			return makeValidDate(year: explicitYear, month: month, day: day, calendar: calendar)
		}
		return resolveAnnualDate(
			month: month,
			day: day,
			currentYear: currentYear,
			today: today,
			direction: direction,
			calendar: calendar
		)
	}

	private static func resolveMoveableHoliday(
		_ key: String,
		explicitYear: Int?,
		currentYear: Int,
		today: Date,
		direction: Direction,
		calendar: Calendar
	) -> Date? {
		let compute: (Int) -> Date?
		switch key {
		case "easter", "easter sunday":
			compute = { easterSunday(year: $0, calendar: calendar) }
		case "good friday":
			compute = { year in
				easterSunday(year: year, calendar: calendar).flatMap { calendar.date(byAdding: .day, value: -2, to: $0) }
			}
		case "easter monday":
			compute = { year in
				easterSunday(year: year, calendar: calendar).flatMap { calendar.date(byAdding: .day, value: 1, to: $0) }
			}
		case "thanksgiving":
			compute = { usThanksgiving(year: $0, calendar: calendar) }
		default:
			return nil
		}

		if let explicitYear {
			return compute(explicitYear)
		}
		guard let thisYear = compute(currentYear) else { return nil }
		switch direction {
		case .since:
			return thisYear > today ? compute(currentYear - 1) : thisYear
		case .until:
			return thisYear < today ? compute(currentYear + 1) : thisYear
		case .auto:
			return thisYear
		}
	}

	/// Anonymous Gregorian algorithm (Meeus/Jones/Butcher) for Gregorian Easter Sunday.
	private static func easterSunday(year: Int, calendar: Calendar) -> Date? {
		guard (1583...9999).contains(year) else { return nil }
		let a = year % 19
		let b = year / 100
		let c = year % 100
		let d = b / 4
		let e = b % 4
		let f = (b + 8) / 25
		let g = (b - f + 1) / 3
		let h = (19 * a + b - d - g + 15) % 30
		let i = c / 4
		let k = c % 4
		let l = (32 + 2 * e + 2 * i - h - k) % 7
		let m = (a + 11 * h + 22 * l) / 451
		let month = (h + l - 7 * m + 114) / 31
		let day = ((h + l - 7 * m + 114) % 31) + 1
		return makeValidDate(year: year, month: month, day: day, calendar: calendar)
	}

	/// Fourth Thursday of November.
	private static func usThanksgiving(year: Int, calendar: Calendar) -> Date? {
		guard let nov1 = makeValidDate(year: year, month: 11, day: 1, calendar: calendar) else { return nil }
		let weekday = calendar.component(.weekday, from: nov1) // 1 = Sun, 5 = Thu
		let offsetToFirstThursday = (5 - weekday + 7) % 7
		let day = 1 + offsetToFirstThursday + 21
		return makeValidDate(year: year, month: 11, day: day, calendar: calendar)
	}

	private static func resolveClockTime(
		_ clock: (hour: Int, minute: Int, second: Int),
		referenceDate: Date,
		direction: Direction,
		calendar: Calendar
	) -> Date? {
		var comps = calendar.dateComponents([.year, .month, .day], from: referenceDate)
		comps.hour = clock.hour
		comps.minute = clock.minute
		comps.second = clock.second
		guard let todayTime = calendar.date(from: comps) else { return nil }
		switch direction {
		case .since:
			return todayTime > referenceDate ? calendar.date(byAdding: .day, value: -1, to: todayTime) : todayTime
		case .until:
			return todayTime < referenceDate ? calendar.date(byAdding: .day, value: 1, to: todayTime) : todayTime
		case .auto:
			return todayTime
		}
	}

	private static func parseDateWithClockTime(
		_ input: String,
		referenceDate: Date,
		direction: Direction,
		calendar: Calendar
	) -> Date? {
		let tokens = input.split(whereSeparator: \.isWhitespace).map(String.init)
		guard tokens.count >= 2 else { return nil }

		// Trailing clock time can be 1 token ("13:30", "5pm") or 2 tokens ("5:30 pm")
		let maxClockTokens = min(2, tokens.count - 1)
		for clockLen in stride(from: maxClockTokens, through: 1, by: -1) {
			let clockStr = tokens[(tokens.count - clockLen)...].joined(separator: " ")
			guard let clock = TimeZoneResolver.parseClockTime(clockStr) else { continue }
			var dateTokens = Array(tokens[..<(tokens.count - clockLen)])
			if let last = dateTokens.last, last.lowercased() == "at" {
				dateTokens.removeLast()
			}
			guard !dateTokens.isEmpty else { continue }
			let dateStr = dateTokens.joined(separator: " ")
			guard let baseDate = parseDate(
				dateStr,
				referenceDate: referenceDate,
				direction: direction,
				calendar: calendar,
				allowTimeZoneSuffix: false
			) else { continue }
			var comps = calendar.dateComponents([.year, .month, .day], from: baseDate)
			comps.hour = clock.hour
			comps.minute = clock.minute
			comps.second = clock.second
			return calendar.date(from: comps)
		}
		return nil
	}

	private static func parseISODate(_ value: String, calendar: Calendar) -> Date? {
		let sep: Character = value.contains("-") ? "-" : (value.contains("/") ? "/" : "\0")
		guard sep != "\0" else { return nil }
		let parts = value.split(separator: sep, omittingEmptySubsequences: false)
		guard parts.count == 3, parts[0].count == 4,
			  let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else {
			return nil
		}
		return makeValidDate(year: year, month: month, day: day, calendar: calendar)
	}

	private static func parseDottedDate(_ value: String, calendar: Calendar) -> Date? {
		guard value.contains(".") else { return nil }
		let parts = value.split(separator: ".", omittingEmptySubsequences: false)
		guard parts.count == 3, parts[2].count == 4,
			  let day = Int(parts[0]), let month = Int(parts[1]), let year = Int(parts[2]) else {
			return nil
		}
		return makeValidDate(year: year, month: month, day: day, calendar: calendar)
	}

	private static func parseDayToken(_ token: String) -> Int? {
		var s = token.lowercased()
		for suffix in ["st", "nd", "rd", "th"] where s.hasSuffix(suffix) {
			s = String(s.dropLast(suffix.count))
			break
		}
		guard !s.isEmpty, s.allSatisfy(\.isNumber), let day = Int(s), (1...31).contains(day) else {
			return nil
		}
		return day
	}

	private static func parseYearToken(_ token: String) -> Int? {
		guard token.allSatisfy(\.isNumber), token.count <= 4, let year = Int(token), (1...9999).contains(year) else {
			return nil
		}
		return year
	}

	private static func makeValidDate(year: Int, month: Int, day: Int, calendar: Calendar) -> Date? {
		var components = DateComponents()
		components.calendar = calendar
		components.year = year
		components.month = month
		components.day = day
		guard let date = calendar.date(from: components) else { return nil }
		// Reject rolled-over dates like February 30
		let check = calendar.dateComponents([.year, .month, .day], from: date)
		guard check.year == year, check.month == month, check.day == day else { return nil }
		return calendar.startOfDay(for: date)
	}

	// MARK: - Formatting

	private static func formatResult(
		unit: Unit,
		from startDate: Date,
		to endDate: Date,
		expression: String,
		calendar: Calendar,
		locale: Locale
	) -> Result {
		if unit.isSubDay {
			let seconds = endDate.timeIntervalSince(startDate)
			let numericValue: Double
			let maxFractionDigits: Int
			switch unit {
			case .seconds:
				numericValue = seconds.rounded()
				maxFractionDigits = 0
			case .minutes:
				numericValue = seconds / 60.0
				maxFractionDigits = 2
			default:
				numericValue = seconds / 3600.0
				maxFractionDigits = 2
			}
			let formattedNumber = formatValue(numericValue, maxFractionDigits: maxFractionDigits, locale: locale)
			let unitLabel = abs(abs(numericValue) - 1.0) < 1e-9 ? unit.singularName : unit.pluralName

			let dateFormatter = DateFormatter()
			dateFormatter.calendar = calendar
			dateFormatter.locale = locale
			dateFormatter.dateStyle = .medium
			dateFormatter.timeStyle = .short
			let rangeLabel = "\(dateFormatter.string(from: startDate)) → \(dateFormatter.string(from: endDate))"

			let absSeconds = Int(abs(seconds).rounded())
			let wholeDays = absSeconds / 86_400
			let remHours = (absSeconds % 86_400) / 3_600
			let remMins = (absSeconds % 3_600) / 60
			let remSecs = absSeconds % 60
			let summary: String
			if wholeDays > 0 {
				summary = remMins == 0
					? "\(wholeDays)d \(remHours)h"
					: "\(wholeDays)d \(remHours)h \(remMins)m"
			} else if remHours > 0 {
				summary = remMins == 0 ? "\(remHours)h" : "\(remHours)h \(remMins)m"
			} else if remMins > 0 {
				summary = remSecs == 0 ? "\(remMins)m" : "\(remMins)m \(remSecs)s"
			} else {
				summary = "\(remSecs)s"
			}

			return Result(
				unit: unit,
				numericText: formattedNumber,
				title: "\(formattedNumber) \(unitLabel)",
				detail: "\(rangeLabel)  •  \(summary)",
				expression: expression
			)
		}

		let start = calendar.startOfDay(for: startDate)
		let end = calendar.startOfDay(for: endDate)
		let signedDays = calendar.dateComponents([.day], from: start, to: end).day ?? 0
		let sign = signedDays < 0 ? -1.0 : 1.0
		let earlier = min(start, end)
		let later = max(start, end)
		let absDays = abs(signedDays)

		let numericValue: Double
		let maxFractionDigits: Int
		switch unit {
		case .seconds, .minutes, .hours:
			numericValue = Double(signedDays) * 24.0
			maxFractionDigits = 2
		case .days:
			numericValue = Double(signedDays)
			maxFractionDigits = 0
		case .weeks:
			numericValue = Double(signedDays) / 7.0
			maxFractionDigits = 2
		case .months:
			let comps = calendar.dateComponents([.month, .day], from: earlier, to: later)
			let m = Double(comps.month ?? 0)
			let d = Double(comps.day ?? 0)
			numericValue = sign * (m + d / 30.436875)
			maxFractionDigits = 2
		case .years:
			let comps = calendar.dateComponents([.year, .day], from: earlier, to: later)
			let y = Double(comps.year ?? 0)
			let d = Double(comps.day ?? 0)
			numericValue = sign * (y + d / 365.2425)
			maxFractionDigits = 2
		case .centuries:
			let comps = calendar.dateComponents([.year, .day], from: earlier, to: later)
			let y = Double(comps.year ?? 0) + Double(comps.day ?? 0) / 365.2425
			numericValue = sign * (y / 100.0)
			maxFractionDigits = 4
		case .millennia:
			let comps = calendar.dateComponents([.year, .day], from: earlier, to: later)
			let y = Double(comps.year ?? 0) + Double(comps.day ?? 0) / 365.2425
			numericValue = sign * (y / 1000.0)
			maxFractionDigits = 4
		case .kin:
			numericValue = Double(signedDays)
			maxFractionDigits = 0
		case .uinal:
			numericValue = Double(signedDays) / 20.0
			maxFractionDigits = 2
		case .tun:
			numericValue = Double(signedDays) / 360.0
			maxFractionDigits = 3
		case .katun:
			numericValue = Double(signedDays) / 7_200.0
			maxFractionDigits = 4
		case .baktun:
			numericValue = Double(signedDays) / 144_000.0
			maxFractionDigits = 5
		case .pictun:
			numericValue = Double(signedDays) / 2_880_000.0
			maxFractionDigits = 6
		}

		let formattedNumber = formatValue(numericValue, maxFractionDigits: maxFractionDigits, locale: locale)
		let unitLabel = abs(abs(numericValue) - 1.0) < 1e-9 ? unit.singularName : unit.pluralName
		let dateFormatter = DateFormatter()
		dateFormatter.calendar = calendar
		dateFormatter.locale = locale
		dateFormatter.dateStyle = .medium
		dateFormatter.timeStyle = .none
		let rangeLabel = "\(dateFormatter.string(from: start)) → \(dateFormatter.string(from: end))"

		let breakdown: String
		switch unit {
		case .days:
			breakdown = rangeLabel
		case .weeks:
			let wholeWeeks = absDays / 7
			let remDays = absDays % 7
			breakdown = remDays == 0
				? "\(rangeLabel)  •  \(absDays) days"
				: "\(rangeLabel)  •  \(wholeWeeks)w \(remDays)d (\(absDays) days)"
		case .kin:
			breakdown = "\(rangeLabel)  •  1 kin = 1 day"
		case .uinal:
			breakdown = "\(rangeLabel)  •  \(absDays) days (1 uinal = 20 days)"
		case .tun:
			breakdown = "\(rangeLabel)  •  \(absDays) days (1 tun = 360 days)"
		case .katun:
			breakdown = "\(rangeLabel)  •  \(absDays) days (1 katun = 7,200 days)"
		case .baktun:
			breakdown = "\(rangeLabel)  •  \(absDays) days (1 baktun = 144,000 days)"
		case .pictun:
			breakdown = "\(rangeLabel)  •  \(absDays) days (1 pictun = 2,880,000 days)"
		default:
			breakdown = "\(rangeLabel)  •  \(absDays) days"
		}

		return Result(
			unit: unit,
			numericText: formattedNumber,
			title: "\(formattedNumber) \(unitLabel)",
			detail: breakdown,
			expression: expression
		)
	}

	private static func formatValue(_ value: Double, maxFractionDigits: Int, locale: Locale) -> String {
		if value.rounded(.towardZero) == value, abs(value) < Double(Int64.max / 2) {
			return String(Int64(value))
		}
		let formatter = NumberFormatter()
		formatter.locale = locale
		formatter.numberStyle = .decimal
		formatter.usesGroupingSeparator = false
		formatter.maximumFractionDigits = maxFractionDigits
		formatter.minimumFractionDigits = 0
		return formatter.string(from: NSNumber(value: value)) ?? String(value)
	}
}

/// Builds `@seconds`, `@minutes`, `@hours`, `@days`, `@weeks`, `@months`, `@years`, `@cent`, `@mill`, and Mayan Long Count launcher rows.
enum DateCalculationQuery {
	static let commands: [(name: String, title: String, hint: String, symbol: String)] = [
		("seconds", "Seconds Since or Until Time/Date", "Alias: @sec  •  e.g. @seconds until new year", "clock"),
		("minutes", "Minutes Since or Until Time/Date", "Alias: @min  •  e.g. @minutes since 13:30 in Berlin", "clock"),
		("hours", "Hours Since or Until Time/Date", "e.g. @hours since 12:00 UTC, @hours until xmas", "clock"),
		("days", "Days Since or Until Date", "e.g. @days until xmas, @days since June 2 2023", "calendar"),
		("weeks", "Weeks Since or Until Date", "e.g. @weeks since 12th of April", "calendar"),
		("months", "Months Since or Until Date", "e.g. @months since 2023-06-02", "calendar"),
		("years", "Years Since or Until Date", "e.g. @years since 1995-01-01", "calendar"),
		("cent", "Centuries Since or Until Date", "Alias: @centuries  •  e.g. @cent 1776", "calendar"),
		("mill", "Millennia Since or Until Date", "Alias: @millennia  •  e.g. @mill 1066", "calendar"),
		("kin", "Kins Since or Until Date", "Mayan Long Count (1 day)  •  e.g. @kin 2012-12-21", "calendar"),
		("uinal", "Uinals Since or Until Date", "Alias: @winal  •  Mayan Long Count (20 days)  •  e.g. @uinal 2012-12-21", "calendar"),
		("tun", "Tuns Since or Until Date", "Mayan Long Count (360 days)  •  e.g. @tun 2012-12-21", "calendar"),
		("katun", "Katuns Since or Until Date", "Mayan Long Count (7,200 days)  •  e.g. @katun 2012-12-21", "calendar"),
		("baktun", "Baktuns Since or Until Date", "Mayan Long Count (144,000 days)  •  e.g. @baktun 2012-12-21", "calendar"),
		("pictun", "Pictuns Since or Until Date", "Mayan Long Count (2,880,000 days)  •  e.g. @pictun 2012-12-21", "calendar")
	]

	static func items(
		command: String,
		argument: String,
		now: Date = Date(),
		calendar: Calendar = .current,
		locale: Locale = .current
	) -> [LauncherItem]? {
		guard let unit = DateCalculator.Unit.parse(command) else { return nil }
		let icon = NSImage(systemSymbolName: unit.isSubDay ? "clock" : "calendar", accessibilityDescription: nil) ?? NSImage()
		icon.size = NSSize(width: 32, height: 32)

		let trimmed = argument.trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmed.isEmpty {
			return [
				LauncherItem(
					id: "date:hint:\(unit.rawValue)",
					kind: .utility(.informational),
					title: "@\(command) — \(unit.pluralName.capitalized) Calculator",
					subtitle: "Type a date or holiday, e.g. until xmas, since 21st September, easter, midnight, or 2023-06-02 to 2026-12-15",
					url: nil,
					uti: nil,
					score: 1400,
					icon: icon,
					matchClass: 3
				)
			]
		}

		guard let result = DateCalculator.evaluateCommand(
			unit: unit,
			argument: trimmed,
			now: now,
			calendar: calendar,
			locale: locale
		) else {
			return [
				LauncherItem(
					id: "date:parse:\(unit.rawValue):\(trimmed)",
					kind: .utility(.informational),
					title: "Couldn’t parse date “\(trimmed)”",
					subtitle: "Try e.g. 21st September, 12th of April, June 2 2023, 2023-06-02, or 1969",
					url: nil,
					uti: nil,
					score: 1400,
					icon: icon,
					matchClass: 3
				)
			]
		}

		return [
			LauncherItem(
				id: "util:date:\(unit.rawValue):\(trimmed)",
				kind: .utility(.calculator(expression: result.expression, result: result.numericText)),
				title: result.title,
				subtitle: "\(result.detail)  •  Press ↩ or ⌘C to copy",
				url: nil,
				uti: nil,
				score: 1400,
				icon: icon,
				matchClass: 3
			)
		]
	}

	static func naturalItem(
		for query: String,
		now: Date = Date(),
		calendar: Calendar = .current,
		locale: Locale = .current
	) -> LauncherItem? {
		guard let result = DateCalculator.evaluateNaturalQuery(query, now: now, calendar: calendar, locale: locale) else {
			return nil
		}
		let icon = NSImage(systemSymbolName: result.unit.isSubDay ? "clock" : "calendar", accessibilityDescription: nil) ?? NSImage()
		icon.size = NSSize(width: 32, height: 32)
		return LauncherItem(
			id: "util:date:natural:\(query)",
			kind: .utility(.calculator(expression: result.expression, result: result.numericText)),
			title: result.title,
			subtitle: "\(result.detail)  •  Press = to fill, ↩ or ⌘C to copy",
			url: nil,
			uti: nil,
			score: 1400,
			icon: icon,
			matchClass: 3
		)
	}
}
