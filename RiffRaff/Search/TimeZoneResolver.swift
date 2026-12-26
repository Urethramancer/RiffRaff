import Foundation

/// Resolves timezone abbreviations, UTC offsets, IANA identifiers, and city/region names,
/// and parses clock times for timezone-relative date/time calculations.
nonisolated enum TimeZoneResolver {
	private static let bindWords: Set<String> = ["in", "at", "of", "from", "for"]
	private static let trailingNoiseWords: Set<String> = ["time", "tz", "timezone"]

	private static let fixedOffsetAbbreviations: [String: Int] = [
		"utc": 0, "gmt": 0, "z": 0,
		"wet": 0, "west": 3_600, "bst": 3_600,
		"cet": 3_600, "cest": 7_200,
		"eet": 7_200, "eest": 10_800,
		"msk": 10_800, "trt": 10_800,
		"gst": 14_400, "pkt": 18_000, "ist": 19_800,
		"ict": 25_200, "wib": 25_200,
		"sgt": 28_800, "hkt": 28_800, "pht": 28_800, "awst": 28_800,
		"jst": 32_400, "kst": 32_400,
		"acst": 34_200, "acdt": 37_800,
		"aest": 36_000, "aedt": 39_600,
		"nzst": 43_200, "nzdt": 46_800,
		"est": -18_000, "edt": -14_400,
		"cst": -21_600, "cdt": -18_000,
		"mst": -25_200, "mdt": -21_600,
		"pst": -28_800, "pdt": -25_200,
		"akst": -32_400, "akdt": -28_800,
		"hst": -36_000,
		"brt": -10_800, "art": -10_800,
		"wat": 3_600, "cat": 7_200, "sast": 7_200, "eat": 10_800
	]

	private static let regionAliases: [String: String] = [
		"uk": "Europe/London", "england": "Europe/London", "britain": "Europe/London",
		"ireland": "Europe/Dublin", "portugal": "Europe/Lisbon", "iceland": "Atlantic/Reykjavik",
		"norway": "Europe/Oslo", "sweden": "Europe/Stockholm", "denmark": "Europe/Copenhagen",
		"germany": "Europe/Berlin", "france": "Europe/Paris", "spain": "Europe/Madrid",
		"italy": "Europe/Rome", "netherlands": "Europe/Amsterdam", "holland": "Europe/Amsterdam",
		"belgium": "Europe/Brussels", "switzerland": "Europe/Zurich", "austria": "Europe/Vienna",
		"poland": "Europe/Warsaw", "finland": "Europe/Helsinki", "greece": "Europe/Athens",
		"turkey": "Europe/Istanbul",
		"japan": "Asia/Tokyo", "korea": "Asia/Seoul", "south korea": "Asia/Seoul",
		"china": "Asia/Shanghai", "beijing": "Asia/Shanghai",
		"india": "Asia/Kolkata", "mumbai": "Asia/Kolkata", "delhi": "Asia/Kolkata",
		"new delhi": "Asia/Kolkata", "bangalore": "Asia/Kolkata",
		"singapore": "Asia/Singapore", "hong kong": "Asia/Hong_Kong",
		"taipei": "Asia/Taipei", "bangkok": "Asia/Bangkok", "manila": "Asia/Manila",
		"jakarta": "Asia/Jakarta", "dubai": "Asia/Dubai", "tel aviv": "Asia/Jerusalem",
		"australia": "Australia/Sydney", "new zealand": "Pacific/Auckland",
		"nyc": "America/New_York", "washington": "America/New_York", "dc": "America/New_York",
		"boston": "America/New_York", "miami": "America/New_York",
		"sf": "America/Los_Angeles", "san francisco": "America/Los_Angeles",
		"la": "America/Los_Angeles", "seattle": "America/Los_Angeles",
		"dallas": "America/Chicago", "austin": "America/Chicago", "houston": "America/Chicago",
		"vancouver": "America/Vancouver", "toronto": "America/Toronto", "montreal": "America/Toronto",
		"sao paulo": "America/Sao_Paulo", "mexico city": "America/Mexico_City",
		"cairo": "Africa/Cairo", "johannesburg": "Africa/Johannesburg", "cape town": "Africa/Johannesburg"
	]

	private static let ianaCityIndex: [String: String] = {
		var map: [String: String] = [:]
		for id in TimeZone.knownTimeZoneIdentifiers {
			let lowerID = id.lowercased()
			map[lowerID] = id
			if let slash = id.lastIndex(of: "/") {
				let city = id[id.index(after: slash)...]
					.replacingOccurrences(of: "_", with: " ")
					.lowercased()
				if map[city] == nil {
					map[city] = id
				}
			}
		}
		return map
	}()

	/// Resolves a timezone string (abbreviation, UTC offset, IANA ID, or city/country name).
	static func resolve(_ raw: String) -> TimeZone? {
		var tokens = raw
			.trimmingCharacters(in: .whitespacesAndNewlines)
			.split(whereSeparator: \.isWhitespace)
			.map(String.init)
		while let first = tokens.first, bindWords.contains(first.lowercased()) {
			tokens.removeFirst()
		}
		while let last = tokens.last, trailingNoiseWords.contains(last.lowercased()) {
			tokens.removeLast()
		}
		guard !tokens.isEmpty else { return nil }
		let joined = tokens.joined(separator: " ")
		let lower = joined.lowercased()

		// Reject pure numbers (e.g. a 4-digit year like "2023")
		if lower.allSatisfy(\.isNumber) { return nil }

		if let seconds = fixedOffsetAbbreviations[lower] {
			return TimeZone(secondsFromGMT: seconds)
		}

		if let offsetTZ = parseNumericOffset(lower) {
			return offsetTZ
		}

		if let aliasID = regionAliases[lower], let tz = TimeZone(identifier: aliasID) {
			return tz
		}

		if let ianaID = ianaCityIndex[lower], let tz = TimeZone(identifier: ianaID) {
			return tz
		}

		if tokens.count == 1, let tz = TimeZone(abbreviation: joined.uppercased()) {
			return tz
		}

		return nil
	}

	/// Splits a trailing timezone or city phrase (e.g. `13:30 in Berlin`, `12:00 UTC`, `noon New York`)
	/// into its date/time prefix, resolved `TimeZone`, and the matched trailing text, swallowing bind words like `in` or `at`.
	static func splitTrailingTimeZone(_ input: String) -> (datePart: String, timeZone: TimeZone, matchedText: String)? {
		let tokens = input
			.trimmingCharacters(in: .whitespacesAndNewlines)
			.split(whereSeparator: \.isWhitespace)
			.map(String.init)
		guard tokens.count >= 2 else { return nil }

		// Try up to 4 trailing tokens (e.g. "in New York time" or "San Francisco")
		let maxSuffix = min(4, tokens.count - 1)
		for suffixLen in stride(from: maxSuffix, through: 1, by: -1) {
			let candidateSlice = tokens[(tokens.count - suffixLen)...]
			let candidate = candidateSlice.joined(separator: " ")
			guard let tz = resolve(candidate) else { continue }

			var prefixTokens = Array(tokens[..<(tokens.count - suffixLen)])
			while let last = prefixTokens.last, bindWords.contains(last.lowercased()) {
				prefixTokens.removeLast()
			}
			guard !prefixTokens.isEmpty else { continue }
			return (prefixTokens.joined(separator: " "), tz, candidate)
		}
		return nil
	}

	/// Parses clock times such as `12:00`, `13:30`, `9:05:30`, `5pm`, `5:30 pm`, or `12am`.
	static func parseClockTime(_ raw: String) -> (hour: Int, minute: Int, second: Int)? {
		let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		guard !trimmed.isEmpty else { return nil }

		var working = trimmed
		var meridiem: String?
		if working.hasSuffix("am") {
			meridiem = "am"
			working = String(working.dropLast(2)).trimmingCharacters(in: .whitespaces)
		} else if working.hasSuffix("pm") {
			meridiem = "pm"
			working = String(working.dropLast(2)).trimmingCharacters(in: .whitespaces)
		}

		let parts = working.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
		let hour: Int
		let minute: Int
		let second: Int

		if parts.count == 1 {
			// Bare hour requires am/pm (e.g. "5pm", not plain "5")
			guard meridiem != nil, parts[0].allSatisfy(\.isNumber), let h = Int(parts[0]) else { return nil }
			hour = h
			minute = 0
			second = 0
		} else if parts.count == 2 || parts.count == 3 {
			guard parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
				  let h = Int(parts[0]), let m = Int(parts[1]) else { return nil }
			let s = parts.count == 3 ? (Int(parts[2]) ?? -1) : 0
			guard s >= 0 else { return nil }
			hour = h
			minute = m
			second = s
		} else {
			return nil
		}

		guard (0...59).contains(minute), (0...59).contains(second) else { return nil }

		if let meridiem {
			guard (1...12).contains(hour) else { return nil }
			let resolvedHour: Int
			if meridiem == "am" {
				resolvedHour = (hour == 12) ? 0 : hour
			} else {
				resolvedHour = (hour == 12) ? 12 : hour + 12
			}
			return (resolvedHour, minute, second)
		}

		guard (0...23).contains(hour) else { return nil }
		return (hour, minute, second)
	}

	private static func parseNumericOffset(_ lower: String) -> TimeZone? {
		var s = lower
		if s.hasPrefix("utc") {
			s = String(s.dropFirst(3))
		} else if s.hasPrefix("gmt") {
			s = String(s.dropFirst(3))
		}
		guard let first = s.first, first == "+" || first == "-" else { return nil }
		let sign = first == "-" ? -1 : 1
		let rest = String(s.dropFirst())
		guard !rest.isEmpty else { return nil }

		let hours: Int
		let minutes: Int
		if rest.contains(":") {
			let parts = rest.split(separator: ":", omittingEmptySubsequences: false)
			guard parts.count == 2,
				  parts[0].allSatisfy(\.isNumber), parts[1].allSatisfy(\.isNumber),
				  let h = Int(parts[0]), let m = Int(parts[1]) else { return nil }
			hours = h
			minutes = m
		} else if rest.count == 4, rest.allSatisfy(\.isNumber),
				  let h = Int(rest.prefix(2)), let m = Int(rest.suffix(2)) {
			hours = h
			minutes = m
		} else if (1...2).contains(rest.count), rest.allSatisfy(\.isNumber), let h = Int(rest) {
			hours = h
			minutes = 0
		} else {
			return nil
		}

		guard (0...18).contains(hours), (0...59).contains(minutes) else { return nil }
		let totalSeconds = sign * (hours * 3_600 + minutes * 60)
		return TimeZone(secondsFromGMT: totalSeconds)
	}
}
