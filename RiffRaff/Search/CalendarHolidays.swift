import Foundation

/// Regional holiday tradition used when resolving named calendar days (such as Christmas, Easter, and Midsummer).
nonisolated enum HolidayTradition: String, Codable, CaseIterable, Identifiable, Sendable {
	case automatic
	case scandinavian
	case centralEuropean = "central_european"
	case westernEuropean = "western_european"
	case english
	case northAmerican = "north_american"
	case orthodox

	var id: Self { self }

	var displayName: String {
		switch self {
		case .automatic: return "Automatic (System Region)"
		case .scandinavian: return "Scandinavian / Nordic"
		case .centralEuropean: return "Central & Eastern European"
		case .westernEuropean: return "Western & Southern European"
		case .english: return "English / British"
		case .northAmerican: return "North American"
		case .orthodox: return "Eastern Orthodox"
		}
	}

	var summary: String {
		switch self {
		case .automatic:
			return "Follows your macOS region setting"
		case .scandinavian:
			return "Christmas on 24 Dec, Western Easter, Sankthans 23 Jun, Father’s Day 2nd Sun Nov"
		case .centralEuropean:
			return "Christmas on 24 Dec, Western Easter, Midsummer 24 Jun, Mother’s Day 2nd Sun May"
		case .westernEuropean:
			return "Christmas on 25 Dec, Western Easter, Epiphany 6 Jan, Midsummer 24 Jun"
		case .english:
			return "Christmas on 25 Dec, Western Easter, Mothering Sunday, Boxing Day 26 Dec"
		case .northAmerican:
			return "Christmas on 25 Dec, Western Easter, Thanksgiving, Independence Day 4 Jul"
		case .orthodox:
			return "Christmas on 7 Jan, Orthodox Easter, Christmas Eve 6 Jan, Epiphany 19 Jan"
		}
	}

	/// Country-specific currency codes that unambiguously identify a single country when customised in macOS settings.
	private static let currencyToRegion: [String: String] = [
		"NOK": "NO", "SEK": "SE", "DKK": "DK", "ISK": "IS",
		"PLN": "PL", "CZK": "CZ", "HUF": "HU", "CHF": "CH",
		"GBP": "GB", "CAD": "CA", "AUD": "AU", "NZD": "NZ",
		"RUB": "RU", "RSD": "RS", "UAH": "UA", "RON": "RO",
		"BGN": "BG", "GEL": "GE", "BYN": "BY", "MKD": "MK",
		"MXN": "MX", "BRL": "BR", "ARS": "AR", "CLP": "CL",
		"COP": "CO", "PEN": "PE", "UYU": "UY", "JPY": "JP", "INR": "IN"
	]

	/// Geographic IANA timezone identifiers mapped to ISO 3166-1 alpha-2 region codes.
	private static let timeZoneToRegion: [String: String] = [
		"Europe/Oslo": "NO", "Arctic/Longyearbyen": "NO",
		"Europe/Stockholm": "SE",
		"Europe/Copenhagen": "DK", "Atlantic/Faroe": "FO",
		"Europe/Helsinki": "FI", "Europe/Mariehamn": "AX",
		"Atlantic/Reykjavik": "IS",
		"Europe/Berlin": "DE", "Europe/Busingen": "DE",
		"Europe/Vienna": "AT",
		"Europe/Zurich": "CH", "Europe/Vaduz": "LI",
		"Europe/Warsaw": "PL",
		"Europe/Prague": "CZ", "Europe/Bratislava": "SK",
		"Europe/Budapest": "HU",
		"Europe/Tallinn": "EE", "Europe/Riga": "LV", "Europe/Vilnius": "LT",
		"Europe/Ljubljana": "SI", "Europe/Zagreb": "HR",
		"Europe/Lisbon": "PT", "Atlantic/Madeira": "PT", "Atlantic/Azores": "PT",
		"Europe/Paris": "FR", "Europe/Madrid": "ES", "Atlantic/Canary": "ES",
		"Europe/Rome": "IT", "Europe/Amsterdam": "NL", "Europe/Brussels": "BE", "Europe/Luxembourg": "LU",
		"Europe/London": "GB", "Europe/Dublin": "IE",
		"Australia/Sydney": "AU", "Australia/Melbourne": "AU", "Australia/Brisbane": "AU",
		"Australia/Perth": "AU", "Australia/Adelaide": "AU", "Australia/Hobart": "AU", "Australia/Darwin": "AU",
		"Pacific/Auckland": "NZ", "Africa/Johannesburg": "ZA",
		"America/New_York": "US", "America/Chicago": "US", "America/Denver": "US",
		"America/Los_Angeles": "US", "America/Phoenix": "US", "America/Anchorage": "US", "Pacific/Honolulu": "US",
		"America/Toronto": "CA", "America/Vancouver": "CA", "America/Montreal": "CA",
		"America/Edmonton": "CA", "America/Winnipeg": "CA", "America/Halifax": "CA", "America/St_Johns": "CA",
		"Europe/Moscow": "RU", "Europe/Kaliningrad": "RU", "Asia/Yekaterinburg": "RU", "Asia/Vladivostok": "RU",
		"Europe/Belgrade": "RS", "Europe/Minsk": "BY", "Asia/Tbilisi": "GE",
		"Europe/Podgorica": "ME", "Europe/Skopje": "MK",
		"Europe/Athens": "GR", "Asia/Nicosia": "CY",
		"Europe/Bucharest": "RO", "Europe/Sofia": "BG", "Europe/Kyiv": "UA", "Europe/Kiev": "UA",
		"Europe/Chisinau": "MD", "Asia/Yerevan": "AM", "Africa/Addis_Ababa": "ET"
	]

	/// Infers the user's effective ISO region code from granular macOS locale, currency, and timezone settings.
	/// Respects custom overrides such as British English language with Norwegian currency (`NOK`) and/or `Europe/Oslo` timezone.
	static func inferredRegionCode(
		locale: Locale = .autoupdatingCurrent,
		timeZone: TimeZone = .autoupdatingCurrent
	) -> String? {
		let localeRegion = locale.region?.identifier.uppercased()
		let currencyCode = locale.currency?.identifier.uppercased()
		let currencyRegion = currencyCode.flatMap { currencyToRegion[$0] }
		let tzRegion = timeZoneToRegion[timeZone.identifier]

		// 1. Explicit currency customisation (e.g. British English locale with Norwegian NOK currency).
		if let currencyRegion, currencyRegion != localeRegion {
			return currencyRegion
		}
		// 2. Geographic timezone when locale region is absent or a common English language default (GB/US/001/150).
		if let tzRegion, localeRegion == nil || localeRegion == "GB" || localeRegion == "US" || localeRegion == "001" || localeRegion == "150" {
			return tzRegion
		}
		// 3. Locale's explicit region, falling back to timezone or currency.
		return localeRegion ?? tzRegion ?? currencyRegion
	}

	/// Resolves `.automatic` to a concrete regional tradition using granular locale, currency, and timezone signals.
	func resolved(
		for locale: Locale = .autoupdatingCurrent,
		timeZone: TimeZone = .autoupdatingCurrent
	) -> HolidayTradition {
		guard self == .automatic else { return self }
		let region = Self.inferredRegionCode(locale: locale, timeZone: timeZone) ?? ""
		switch region {
		case "NO", "SE", "DK", "FI", "IS", "FO", "AX":
			return .scandinavian
		case "DE", "AT", "CH", "LI", "PL", "CZ", "SK", "HU", "LT", "LV", "EE", "SI", "HR", "PT",
			 "AR", "BR", "CL", "CO", "MX", "PE", "UY", "VE":
			return .centralEuropean
		case "FR", "ES", "IT", "NL", "BE", "LU", "MC", "AD", "SM", "MT":
			return .westernEuropean
		case "GB", "IE", "AU", "NZ", "ZA":
			return .english
		case "US", "CA":
			return .northAmerican
		case "RU", "RS", "BY", "GE", "KZ", "ME", "MK", "ET", "GR", "CY", "RO", "BG", "UA", "MD", "AM":
			return .orthodox
		default:
			return .english
		}
	}
}

/// Resolves named calendar days, regional holidays, historical epochs, and on-the-fly calendar grammar.
nonisolated enum CalendarHolidays {
	struct Override: Equatable {
		let tradition: HolidayTradition
		let regionCode: String?
	}

	private static let revisedJulianRegions: Set<String> = ["GR", "CY", "RO", "BG", "UA"]
	private static let trailingBindWords: Set<String> = ["in", "per", "by", "for", "of", "as", "using", "on"]
	private static let trailingOptionalWords: Set<String> = ["calendar", "tradition", "style"]

	private static let modifierLookup: [String: Override] = [
		// Scandinavian / Nordic
		"scandinavian": Override(tradition: .scandinavian, regionCode: nil),
		"scandinavia": Override(tradition: .scandinavian, regionCode: nil),
		"scandi": Override(tradition: .scandinavian, regionCode: nil),
		"nordic": Override(tradition: .scandinavian, regionCode: nil),
		"norwegian": Override(tradition: .scandinavian, regionCode: "NO"),
		"norway": Override(tradition: .scandinavian, regionCode: "NO"),
		"no": Override(tradition: .scandinavian, regionCode: "NO"),
		"swedish": Override(tradition: .scandinavian, regionCode: "SE"),
		"sweden": Override(tradition: .scandinavian, regionCode: "SE"),
		"se": Override(tradition: .scandinavian, regionCode: "SE"),
		"danish": Override(tradition: .scandinavian, regionCode: "DK"),
		"denmark": Override(tradition: .scandinavian, regionCode: "DK"),
		"dk": Override(tradition: .scandinavian, regionCode: "DK"),
		"finnish": Override(tradition: .scandinavian, regionCode: "FI"),
		"finland": Override(tradition: .scandinavian, regionCode: "FI"),
		"fi": Override(tradition: .scandinavian, regionCode: "FI"),
		"icelandic": Override(tradition: .scandinavian, regionCode: "IS"),
		"iceland": Override(tradition: .scandinavian, regionCode: "IS"),

		// Central & Eastern European (24 Dec Christmas, Western Easter)
		"central european": Override(tradition: .centralEuropean, regionCode: nil),
		"central europe": Override(tradition: .centralEuropean, regionCode: nil),
		"european": Override(tradition: .centralEuropean, regionCode: nil),
		"europe": Override(tradition: .centralEuropean, regionCode: nil),
		"continental": Override(tradition: .centralEuropean, regionCode: nil),
		"eu": Override(tradition: .centralEuropean, regionCode: nil),
		"german": Override(tradition: .centralEuropean, regionCode: "DE"),
		"germany": Override(tradition: .centralEuropean, regionCode: "DE"),
		"de": Override(tradition: .centralEuropean, regionCode: "DE"),
		"austrian": Override(tradition: .centralEuropean, regionCode: "AT"),
		"austria": Override(tradition: .centralEuropean, regionCode: "AT"),
		"swiss": Override(tradition: .centralEuropean, regionCode: "CH"),
		"switzerland": Override(tradition: .centralEuropean, regionCode: "CH"),
		"polish": Override(tradition: .centralEuropean, regionCode: "PL"),
		"poland": Override(tradition: .centralEuropean, regionCode: "PL"),
		"czech": Override(tradition: .centralEuropean, regionCode: "CZ"),
		"czechia": Override(tradition: .centralEuropean, regionCode: "CZ"),
		"slovak": Override(tradition: .centralEuropean, regionCode: "SK"),
		"slovakia": Override(tradition: .centralEuropean, regionCode: "SK"),
		"hungarian": Override(tradition: .centralEuropean, regionCode: "HU"),
		"hungary": Override(tradition: .centralEuropean, regionCode: "HU"),
		"portuguese": Override(tradition: .centralEuropean, regionCode: "PT"),
		"portugal": Override(tradition: .centralEuropean, regionCode: "PT"),
		"estonian": Override(tradition: .centralEuropean, regionCode: "EE"),
		"estonia": Override(tradition: .centralEuropean, regionCode: "EE"),
		"latvian": Override(tradition: .centralEuropean, regionCode: "LV"),
		"latvia": Override(tradition: .centralEuropean, regionCode: "LV"),
		"lithuanian": Override(tradition: .centralEuropean, regionCode: "LT"),
		"lithuania": Override(tradition: .centralEuropean, regionCode: "LT"),

		// Western & Southern European (25 Dec Christmas, Western Easter)
		"western european": Override(tradition: .westernEuropean, regionCode: nil),
		"western europe": Override(tradition: .westernEuropean, regionCode: nil),
		"western": Override(tradition: .westernEuropean, regionCode: nil),
		"gregorian": Override(tradition: .westernEuropean, regionCode: nil),
		"french": Override(tradition: .westernEuropean, regionCode: "FR"),
		"france": Override(tradition: .westernEuropean, regionCode: "FR"),
		"fr": Override(tradition: .westernEuropean, regionCode: "FR"),
		"spanish": Override(tradition: .westernEuropean, regionCode: "ES"),
		"spain": Override(tradition: .westernEuropean, regionCode: "ES"),
		"es": Override(tradition: .westernEuropean, regionCode: "ES"),
		"italian": Override(tradition: .westernEuropean, regionCode: "IT"),
		"italy": Override(tradition: .westernEuropean, regionCode: "IT"),
		"it": Override(tradition: .westernEuropean, regionCode: "IT"),
		"dutch": Override(tradition: .westernEuropean, regionCode: "NL"),
		"netherlands": Override(tradition: .westernEuropean, regionCode: "NL"),
		"holland": Override(tradition: .westernEuropean, regionCode: "NL"),
		"belgian": Override(tradition: .westernEuropean, regionCode: "BE"),
		"belgium": Override(tradition: .westernEuropean, regionCode: "BE"),

		// English / British & Commonwealth
		"english": Override(tradition: .english, regionCode: "GB"),
		"england": Override(tradition: .english, regionCode: "GB"),
		"british": Override(tradition: .english, regionCode: "GB"),
		"britain": Override(tradition: .english, regionCode: "GB"),
		"uk": Override(tradition: .english, regionCode: "GB"),
		"gb": Override(tradition: .english, regionCode: "GB"),
		"irish": Override(tradition: .english, regionCode: "IE"),
		"ireland": Override(tradition: .english, regionCode: "IE"),
		"australian": Override(tradition: .english, regionCode: "AU"),
		"australia": Override(tradition: .english, regionCode: "AU"),
		"new zealand": Override(tradition: .english, regionCode: "NZ"),
		"nz": Override(tradition: .english, regionCode: "NZ"),
		"commonwealth": Override(tradition: .english, regionCode: "GB"),

		// North American
		"north american": Override(tradition: .northAmerican, regionCode: "US"),
		"north america": Override(tradition: .northAmerican, regionCode: "US"),
		"american": Override(tradition: .northAmerican, regionCode: "US"),
		"america": Override(tradition: .northAmerican, regionCode: "US"),
		"us": Override(tradition: .northAmerican, regionCode: "US"),
		"usa": Override(tradition: .northAmerican, regionCode: "US"),
		"canadian": Override(tradition: .northAmerican, regionCode: "CA"),
		"canada": Override(tradition: .northAmerican, regionCode: "CA"),
		"ca": Override(tradition: .northAmerican, regionCode: "CA"),

		// Eastern Orthodox
		"eastern orthodox": Override(tradition: .orthodox, regionCode: nil),
		"orthodox": Override(tradition: .orthodox, regionCode: nil),
		"julian": Override(tradition: .orthodox, regionCode: nil),
		"russian": Override(tradition: .orthodox, regionCode: "RU"),
		"russia": Override(tradition: .orthodox, regionCode: "RU"),
		"ru": Override(tradition: .orthodox, regionCode: "RU"),
		"serbian": Override(tradition: .orthodox, regionCode: "RS"),
		"serbia": Override(tradition: .orthodox, regionCode: "RS"),
		"belarusian": Override(tradition: .orthodox, regionCode: "BY"),
		"belarus": Override(tradition: .orthodox, regionCode: "BY"),
		"georgian": Override(tradition: .orthodox, regionCode: "GE"),
		"georgia": Override(tradition: .orthodox, regionCode: "GE"),
		"greek": Override(tradition: .orthodox, regionCode: "GR"),
		"greece": Override(tradition: .orthodox, regionCode: "GR"),
		"gr": Override(tradition: .orthodox, regionCode: "GR"),
		"romanian": Override(tradition: .orthodox, regionCode: "RO"),
		"romania": Override(tradition: .orthodox, regionCode: "RO"),
		"bulgarian": Override(tradition: .orthodox, regionCode: "BG"),
		"bulgaria": Override(tradition: .orthodox, regionCode: "BG"),
		"ukrainian": Override(tradition: .orthodox, regionCode: "UA"),
		"ukraine": Override(tradition: .orthodox, regionCode: "UA")
	]

	/// Looks up a regional calendar override from a country/tradition phrase (e.g. from a timezone suffix like `"in Norway"`).
	static func override(forPhrase raw: String) -> Override? {
		var tokens = raw
			.trimmingCharacters(in: .whitespacesAndNewlines)
			.lowercased()
			.split(whereSeparator: \.isWhitespace)
			.map(String.init)
		while let first = tokens.first, trailingBindWords.contains(first) {
			tokens.removeFirst()
		}
		while let last = tokens.last, trailingOptionalWords.contains(last) || last == "time" || last == "tz" || last == "timezone" {
			tokens.removeLast()
		}
		guard !tokens.isEmpty else { return nil }
		return modifierLookup[tokens.joined(separator: " ")]
	}

	/// Extracts an inline calendar tradition modifier from a named-date phrase, supporting:
	/// - Parenthetical / bracketed: `xmas (scandinavian)`, `easter [orthodox]`, `xmas (uk) 2027`
	/// - Leading adjective: `scandinavian xmas`, `orthodox easter`, `canadian thanksgiving`, `british mother's day`
	/// - Trailing phrase with optional bind word: `xmas in scandinavia`, `xmas per orthodox`, `xmas nordic`, `xmas orthodox calendar`
	static func extractOverride(from normalised: String) -> (cleaned: String, override: Override?) {
		// 1. Parenthetical or bracketed modifier anywhere in the string.
		for (open, close): (Character, Character) in [("(", ")"), ("[", "]")] {
			if let openIdx = normalised.firstIndex(of: open),
			   let closeIdx = normalised[normalised.index(after: openIdx)...].firstIndex(of: close) {
				let inside = String(normalised[normalised.index(after: openIdx)..<closeIdx])
				if let found = override(forPhrase: inside) {
					let before = normalised[..<openIdx]
					let after = normalised[normalised.index(after: closeIdx)...]
					let rebuilt = (String(before) + " " + String(after))
						.split(whereSeparator: \.isWhitespace)
						.joined(separator: " ")
					if !rebuilt.isEmpty {
						return (rebuilt, found)
					}
				}
			}
		}

		let tokens = normalised.split(whereSeparator: \.isWhitespace).map(String.init)
		guard tokens.count >= 2 else { return (normalised, nil) }

		// 2. Leading 1–2 word modifier (e.g. "central european xmas", "scandinavian xmas", "orthodox easter").
		for prefixLen in stride(from: min(2, tokens.count - 1), through: 1, by: -1) {
			let candidate = tokens[..<prefixLen].joined(separator: " ")
			if let found = modifierLookup[candidate] {
				let remainder = tokens[prefixLen...].joined(separator: " ")
				if !remainder.isEmpty {
					return (remainder, found)
				}
			}
		}

		// 3. Trailing 1–3 word modifier, with optional bind word ("in", "per", "by", ...) and optional "calendar"/"style".
		var trimmedTokens = tokens
		let hadTrailingNoise = trimmedTokens.last.map { trailingOptionalWords.contains($0) } ?? false
		if hadTrailingNoise {
			trimmedTokens.removeLast()
		}
		if trimmedTokens.count >= 2 {
			for suffixLen in stride(from: min(2, trimmedTokens.count - 1), through: 1, by: -1) {
				let candidate = trimmedTokens[(trimmedTokens.count - suffixLen)...].joined(separator: " ")
				guard let found = modifierLookup[candidate] else { continue }
				var prefixTokens = Array(trimmedTokens[..<(trimmedTokens.count - suffixLen)])
				while let last = prefixTokens.last, trailingBindWords.contains(last) {
					prefixTokens.removeLast()
				}
				if !prefixTokens.isEmpty {
					return (prefixTokens.joined(separator: " "), found)
				}
			}
		}

		return (normalised, nil)
	}

	/// Resolves a normalised named holiday or epoch using the active `HolidayTradition`, `Locale`, and any inline override.
	static func resolve(
		_ normalised: String,
		today: Date,
		direction: DateCalculator.Direction,
		calendar: Calendar,
		locale: Locale,
		tradition: HolidayTradition,
		externalOverride: Override? = nil
	) -> Date? {
		// Fixed historical / computing epochs (exact dates, no year rolling or regional variation).
		switch normalised {
		case "unix epoch", "epoch":
			return DateCalculator.makeValidDate(year: 1970, month: 1, day: 1, calendar: calendar)
		case "y2k":
			return DateCalculator.makeValidDate(year: 2000, month: 1, day: 1, calendar: calendar)
		case "moon landing", "apollo 11":
			return DateCalculator.makeValidDate(year: 1969, month: 7, day: 20, calendar: calendar)
		case "mayan calendar", "baktun 13":
			return DateCalculator.makeValidDate(year: 2012, month: 12, day: 21, calendar: calendar)
		default:
			break
		}

		// Extract optional trailing 4-digit year first, then inline tradition override, then re-check trailing year
		// so both "xmas 2027 (orthodox)" and "xmas (orthodox) 2027" work seamlessly.
		let (afterFirstYear, year1) = stripTrailingYear(normalised)
		let (afterOverride, inlineOverride) = extractOverride(from: afterFirstYear)
		let (nameKey, year2) = year1 == nil ? stripTrailingYear(afterOverride) : (afterOverride, year1)
		let explicitYear = year1 ?? year2

		let activeOverride = inlineOverride ?? externalOverride
		let effectiveTradition = activeOverride?.tradition ?? tradition.resolved(for: locale, timeZone: calendar.timeZone)
		let effectiveRegion: String? = if let activeOverride {
			activeOverride.regionCode
		} else if tradition == .automatic {
			HolidayTradition.inferredRegionCode(locale: locale, timeZone: calendar.timeZone)
		} else {
			nil
		}

		let currentYear = calendar.component(.year, from: today)

		if let moveable = resolveMoveableHoliday(
			nameKey,
			explicitYear: explicitYear,
			currentYear: currentYear,
			today: today,
			direction: direction,
			calendar: calendar,
			tradition: effectiveTradition,
			regionCode: effectiveRegion
		) {
			return moveable
		}

		guard let (month, day) = fixedHolidayMonthDay(
			nameKey,
			tradition: effectiveTradition,
			regionCode: effectiveRegion
		) else {
			return nil
		}

		if let explicitYear {
			return DateCalculator.makeValidDate(year: explicitYear, month: month, day: day, calendar: calendar)
		}
		return DateCalculator.resolveAnnualDate(
			month: month,
			day: day,
			currentYear: currentYear,
			today: today,
			direction: direction,
			calendar: calendar
		)
	}

	private static func stripTrailingYear(_ input: String) -> (String, Int?) {
		let words = input.split(separator: " ").map(String.init)
		guard words.count >= 2, let last = words.last, last.count == 4, last.allSatisfy(\.isNumber),
			  let year = Int(last), (1...9999).contains(year) else {
			return (input, nil)
		}
		return (words.dropLast().joined(separator: " "), year)
	}

	private static func usesOrthodoxJulianChristmas(tradition: HolidayTradition, regionCode: String?) -> Bool {
		guard tradition == .orthodox else { return false }
		if let regionCode, revisedJulianRegions.contains(regionCode) {
			return false
		}
		return true
	}

	private static func fixedHolidayMonthDay(
		_ key: String,
		tradition: HolidayTradition,
		regionCode: String?
	) -> (month: Int, day: Int)? {
		switch key {
		// Christmas: follows regional celebration day unless explicitly qualified ("christmas day", "julaften", etc.).
		case "xmas", "christmas", "jul":
			if usesOrthodoxJulianChristmas(tradition: tradition, regionCode: regionCode) {
				return (1, 7)
			}
			switch tradition {
			case .scandinavian, .centralEuropean:
				return (12, 24)
			case .westernEuropean, .english, .northAmerican, .orthodox, .automatic:
				return (12, 25)
			}
		case "xmas eve", "christmas eve":
			return usesOrthodoxJulianChristmas(tradition: tradition, regionCode: regionCode) ? (1, 6) : (12, 24)
		case "julaften", "heiligabend":
			return (12, 24)
		case "christmas day":
			return (12, 25)
		case "boxing day", "st stephen's day", "st stephens day", "2. juledag":
			return (12, 26)
		case "old new year", "orthodox new year":
			return (1, 14)

		// Epiphany / Theophany
		case "epiphany", "three kings", "three kings day", "theophany":
			return usesOrthodoxJulianChristmas(tradition: tradition, regionCode: regionCode) ? (1, 19) : (1, 6)

		// Midsummer (summer solstice is always 21 June)
		case "midsummer":
			switch tradition {
			case .scandinavian:
				return (6, 23)
			case .centralEuropean, .westernEuropean, .orthodox:
				return (6, 24)
			case .english, .northAmerican, .automatic:
				return (6, 21)
			}
		case "sankthans", "sankthansaften", "st hans":
			return (6, 23)
		case "summer solstice":
			return (6, 21)

		// National / Constitution / Independence Days
		case "syttende mai":
			return (5, 17)
		case "constitution day":
			switch regionCode {
			case "DK": return (6, 5)
			case "SE": return (6, 6)
			case "PL", "JP": return (5, 3)
			case "ES": return (12, 6)
			case "US": return (9, 17)
			default: return (5, 17)
			}
		case "independence day":
			switch regionCode {
			case "FI": return (12, 6)
			case "PL": return (11, 11)
			case "UA": return (8, 24)
			case "EE": return (2, 24)
			case "LT": return (2, 16)
			case "LV": return (11, 18)
			case "IN": return (8, 15)
			case "MX": return (9, 16)
			case "BR": return (9, 7)
			default: return (7, 4)
			}
		case "bastille day":
			return (7, 14)
		case "canada day":
			return (7, 1)

		// Universal / widely fixed annual dates
		case "new year", "new years", "new year's", "new years day", "new year's day":
			return (1, 1)
		case "valentine", "valentines", "valentine's", "valentines day", "valentine's day":
			return (2, 14)
		case "pi day":
			return (3, 14)
		case "st patrick", "st patricks", "st patrick's", "st patricks day", "st patrick's day", "saint patrick's day":
			return (3, 17)
		case "april fools", "april fool's", "april fools day", "april fool's day":
			return (4, 1)
		case "earth day":
			return (4, 22)
		case "may day":
			return (5, 1)
		case "star wars day":
			return (5, 4)
		case "halloween", "all hallows eve":
			return (10, 31)
		case "all saints", "all saints day", "all saints' day":
			return (11, 1)
		case "guy fawkes", "bonfire night":
			return (11, 5)
		case "winter solstice", "yule":
			return (12, 21)
		case "nye", "new years eve", "new year's eve":
			return (12, 31)
		default:
			return nil
		}
	}

	private static func resolveMoveableHoliday(
		_ key: String,
		explicitYear: Int?,
		currentYear: Int,
		today: Date,
		direction: DateCalculator.Direction,
		calendar: Calendar,
		tradition: HolidayTradition,
		regionCode: String?
	) -> Date? {
		let easterForYear: (Int) -> Date? = { year in
			tradition == .orthodox
				? orthodoxEasterSunday(year: year, calendar: calendar)
				: gregorianEasterSunday(year: year, calendar: calendar)
		}

		let compute: (Int) -> Date?
		switch key {
		case "easter", "easter sunday":
			compute = easterForYear
		case "good friday":
			compute = { year in
				easterForYear(year).flatMap { calendar.date(byAdding: .day, value: -2, to: $0) }
			}
		case "easter monday":
			compute = { year in
				easterForYear(year).flatMap { calendar.date(byAdding: .day, value: 1, to: $0) }
			}
		case "ascension", "ascension day":
			compute = { year in
				easterForYear(year).flatMap { calendar.date(byAdding: .day, value: 39, to: $0) }
			}
		case "pentecost", "whit sunday":
			compute = { year in
				easterForYear(year).flatMap { calendar.date(byAdding: .day, value: 49, to: $0) }
			}
		case "thanksgiving":
			if regionCode == "CA" {
				compute = { nthWeekday(nth: 2, weekday: 2, month: 10, year: $0, calendar: calendar) }
			} else {
				compute = { nthWeekday(nth: 4, weekday: 5, month: 11, year: $0, calendar: calendar) }
			}
		case "mothering sunday":
			compute = { year in
				gregorianEasterSunday(year: year, calendar: calendar)
					.flatMap { calendar.date(byAdding: .day, value: -21, to: $0) }
			}
		case "mothers day", "mother's day":
			compute = { year in
				mothersDay(year: year, tradition: tradition, regionCode: regionCode, calendar: calendar)
			}
		case "fathers day", "father's day":
			compute = { year in
				fathersDay(year: year, tradition: tradition, regionCode: regionCode, calendar: calendar)
			}
		case "memorial day":
			compute = { lastWeekday(weekday: 2, month: 5, year: $0, calendar: calendar) }
		case "labor day", "labour day":
			if tradition == .northAmerican {
				compute = { nthWeekday(nth: 1, weekday: 2, month: 9, year: $0, calendar: calendar) }
			} else {
				compute = { DateCalculator.makeValidDate(year: $0, month: 5, day: 1, calendar: calendar) }
			}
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

	private static func mothersDay(
		year: Int,
		tradition: HolidayTradition,
		regionCode: String?,
		calendar: Calendar
	) -> Date? {
		switch regionCode {
		case "NO":
			return nthWeekday(nth: 2, weekday: 1, month: 2, year: year, calendar: calendar)
		case "SE", "FR":
			return lastWeekday(weekday: 1, month: 5, year: year, calendar: calendar)
		case "ES", "PT", "HU", "LT":
			return nthWeekday(nth: 1, weekday: 1, month: 5, year: year, calendar: calendar)
		case "PL":
			return DateCalculator.makeValidDate(year: year, month: 5, day: 26, calendar: calendar)
		case "GB", "IE":
			return gregorianEasterSunday(year: year, calendar: calendar)
				.flatMap { calendar.date(byAdding: .day, value: -21, to: $0) }
		case "RU":
			return lastWeekday(weekday: 1, month: 11, year: year, calendar: calendar)
		default:
			break
		}
		switch tradition {
		case .scandinavian:
			return nthWeekday(nth: 2, weekday: 1, month: 2, year: year, calendar: calendar)
		case .english:
			return gregorianEasterSunday(year: year, calendar: calendar)
				.flatMap { calendar.date(byAdding: .day, value: -21, to: $0) }
		case .centralEuropean, .westernEuropean, .northAmerican, .orthodox, .automatic:
			return nthWeekday(nth: 2, weekday: 1, month: 5, year: year, calendar: calendar)
		}
	}

	private static func fathersDay(
		year: Int,
		tradition: HolidayTradition,
		regionCode: String?,
		calendar: Calendar
	) -> Date? {
		switch regionCode {
		case "NO", "SE", "FI", "IS", "EE":
			return nthWeekday(nth: 2, weekday: 1, month: 11, year: year, calendar: calendar)
		case "DK":
			return DateCalculator.makeValidDate(year: year, month: 6, day: 5, calendar: calendar)
		case "DE":
			return gregorianEasterSunday(year: year, calendar: calendar)
				.flatMap { calendar.date(byAdding: .day, value: 39, to: $0) }
		case "ES", "PT", "IT":
			return DateCalculator.makeValidDate(year: year, month: 3, day: 19, calendar: calendar)
		case "AU", "NZ":
			return nthWeekday(nth: 1, weekday: 1, month: 9, year: year, calendar: calendar)
		case "AT", "BE":
			return nthWeekday(nth: 2, weekday: 1, month: 6, year: year, calendar: calendar)
		default:
			break
		}
		switch tradition {
		case .scandinavian:
			return nthWeekday(nth: 2, weekday: 1, month: 11, year: year, calendar: calendar)
		case .centralEuropean:
			return gregorianEasterSunday(year: year, calendar: calendar)
				.flatMap { calendar.date(byAdding: .day, value: 39, to: $0) }
		case .westernEuropean, .english, .northAmerican, .orthodox, .automatic:
			return nthWeekday(nth: 3, weekday: 1, month: 6, year: year, calendar: calendar)
		}
	}

	/// Anonymous Gregorian algorithm (Meeus/Jones/Butcher) for Western Easter Sunday.
	static func gregorianEasterSunday(year: Int, calendar: Calendar) -> Date? {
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
		return DateCalculator.makeValidDate(year: year, month: month, day: day, calendar: calendar)
	}

	/// Meeus Julian algorithm converted to the Gregorian calendar for Eastern Orthodox Easter Sunday.
	static func orthodoxEasterSunday(year: Int, calendar: Calendar) -> Date? {
		guard (1583...9999).contains(year) else { return nil }
		let a = year % 4
		let b = year % 7
		let c = year % 19
		let d = (19 * c + 15) % 30
		let e = (2 * a + 4 * b - d + 34) % 7
		let month = (d + e + 114) / 31
		let day = ((d + e + 114) % 31) + 1
		let gregorianOffset = (year / 100) - (year / 400) - 2
		guard let julianAsGregorian = DateCalculator.makeValidDate(year: year, month: month, day: day, calendar: calendar) else {
			return nil
		}
		return calendar.date(byAdding: .day, value: gregorianOffset, to: julianAsGregorian)
	}

	/// Computes the nth occurrence of a weekday (`1 = Sun ... 7 = Sat`) in a given month and year.
	private static func nthWeekday(nth: Int, weekday: Int, month: Int, year: Int, calendar: Calendar) -> Date? {
		guard nth >= 1,
			  let firstOfMonth = DateCalculator.makeValidDate(year: year, month: month, day: 1, calendar: calendar) else {
			return nil
		}
		let firstWeekday = calendar.component(.weekday, from: firstOfMonth)
		let offset = (weekday - firstWeekday + 7) % 7
		let day = 1 + offset + (nth - 1) * 7
		return DateCalculator.makeValidDate(year: year, month: month, day: day, calendar: calendar)
	}

	/// Computes the last occurrence of a weekday (`1 = Sun ... 7 = Sat`) in a given month and year.
	private static func lastWeekday(weekday: Int, month: Int, year: Int, calendar: Calendar) -> Date? {
		guard let firstOfMonth = DateCalculator.makeValidDate(year: year, month: month, day: 1, calendar: calendar),
			  let range = calendar.range(of: .day, in: .month, for: firstOfMonth),
			  let lastOfMonth = DateCalculator.makeValidDate(year: year, month: month, day: range.count, calendar: calendar) else {
			return nil
		}
		let lastWeekday = calendar.component(.weekday, from: lastOfMonth)
		let offset = (lastWeekday - weekday + 7) % 7
		return DateCalculator.makeValidDate(year: year, month: month, day: range.count - offset, calendar: calendar)
	}
}
