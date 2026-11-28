import Darwin
import Foundation

nonisolated enum RegexEngine: String, Sendable {
	case icu, ere

	var title: String { rawValue.uppercased() }
}

nonisolated enum ClipboardRegex {
	static let patternLimit = 4096
	private static let sampleLimit = 64 * 1024
	private static let matchLimit = 100
	private static let groupLimit = 20
	private static let outputLimit = 128 * 1024

	@concurrent static func test(_ pattern: String, engine: RegexEngine, clipboard: String) async throws -> String {
		guard !pattern.isEmpty, pattern.utf8.count <= patternLimit, !pattern.utf8.contains(0) else {
			throw TextToolError.message("Enter a pattern of 1–\(patternLimit) UTF-8 bytes without a NUL character.")
		}
		let bytes = clipboard.utf8
		let sampled = bytes.count > sampleLimit
		var count = min(sampleLimit, bytes.count)
		if sampled {
			var boundary = bytes.index(bytes.startIndex, offsetBy: count)
			while bytes[boundary] & 0xC0 == 0x80 {
				boundary = bytes.index(before: boundary)
				count -= 1
			}
		}
		let text = String(decoding: bytes.prefix(count), as: UTF8.self)
		let deadline = ContinuousClock.now + .seconds(2)
		let matches: [[String?]]
		switch engine {
		case .icu: matches = try icu(pattern, text: text, deadline: deadline)
		case .ere: matches = try ere(pattern, text: text, deadline: deadline)
		}
		var lines = [
			(matches.count > matchLimit ? "First \(matchLimit) matches" : "\(matches.count) \(matches.count == 1 ? "match" : "matches")")
				+ "  •  \(engine.title)",
		]
		if sampled { lines.append("Tested the first \(sampleLimit / 1024) KiB of clipboard text.") }
		var renderedBytes = 0
		for (index, groups) in matches.prefix(matchLimit).enumerated() {
			var item = [""]
			for (position, value) in groups.prefix(groupLimit + 1).enumerated() {
				let label = position == 0 ? "Match \(index + 1)" : "  Group \(position)"
				item.append("\(label)  \(value ?? "No capture")")
			}
			if groups.count > groupLimit + 1 { item.append("  Group limit reached.") }
			renderedBytes += item.reduce(0) { $0 + $1.utf8.count + 1 }
			if renderedBytes > outputLimit {
				lines.append("Output limit reached.")
				break
			}
			lines += item
		}
		return lines.joined(separator: "\n")
	}

	private static func icu(_ pattern: String, text: String, deadline: ContinuousClock.Instant) throws -> [[String?]] {
		let regex: NSRegularExpression
		do { regex = try NSRegularExpression(pattern: pattern) }
		catch { throw TextToolError.message("Invalid ICU regular expression.") }
		let source = text as NSString
		var matches: [[String?]] = []
		var failed = false
		regex.enumerateMatches(in: text, options: [.reportProgress, .reportCompletion],
			range: NSRange(location: 0, length: source.length)) { match, flags, stop in
			if flags.contains(.internalError) { failed = true }
			if Task.isCancelled || ContinuousClock.now >= deadline || failed {
				stop.pointee = true
				return
			}
			guard let match else { return }
			let groups = (0..<min(match.numberOfRanges, groupLimit + 2)).map { index -> String? in
				let range = match.range(at: index)
				guard range.location != NSNotFound else { return nil }
				let length = min(range.length, 400)
				return capture(source.substring(with: NSRange(location: range.location, length: length)), truncated: length < range.length)
			}
			matches.append(groups)
			if matches.count > matchLimit { stop.pointee = true }
		}
		try checkDeadline(deadline)
		guard !failed else { throw TextToolError.message("The ICU engine reached its matching limit.") }
		return matches
	}

	private static func ere(_ pattern: String, text: String, deadline: ContinuousClock.Instant) throws -> [[String?]] {
		let locale = newlocale(LC_CTYPE_MASK, "en_US.UTF-8", nil)
		let previousLocale = locale.flatMap { uselocale($0) }
		defer {
			if let previousLocale { uselocale(previousLocale) }
			if let locale { freelocale(locale) }
		}
		var regex = regex_t()
		let compile = regcomp(&regex, pattern, REG_EXTENDED)
		guard compile == 0 else { throw regexError(compile, regex: &regex) }
		defer { regfree(&regex) }

		let bytes = Array(text.utf8)
		let required = min(regex.re_nsub + 1, groupLimit + 2)
		var ranges = [regmatch_t](repeating: regmatch_t(), count: required)
		var matches: [[String?]] = []
		return try text.withCString { input in
			var offset = 0
			while offset <= bytes.count, matches.count <= matchLimit {
				try checkDeadline(deadline)
				ranges[0] = regmatch_t(rm_so: regoff_t(offset), rm_eo: regoff_t(bytes.count))
				let flags = REG_STARTEND | (offset > 0 ? REG_NOTBOL : 0)
				let status = regexec(&regex, input, required, &ranges, flags)
				if status == REG_NOMATCH { break }
				guard status == 0 else { throw regexError(status, regex: &regex) }
				matches.append(ranges.map { range in
					guard range.rm_so >= 0, range.rm_eo >= range.rm_so, range.rm_eo <= bytes.count else { return nil }
					let start = Int(range.rm_so)
					let end = min(start + 400, Int(range.rm_eo))
					return capture(String(decoding: bytes[start..<end], as: UTF8.self), truncated: end < range.rm_eo)
				})
				offset = Int(ranges[0].rm_eo)
				if ranges[0].rm_so == ranges[0].rm_eo {
					offset += 1
					while offset < bytes.count, bytes[offset] & 0xC0 == 0x80 { offset += 1 }
				}
			}
			try checkDeadline(deadline)
			return matches
		}
	}

	private static func capture(_ text: String, truncated: Bool) -> String {
		let prefix = text.prefix(200)
		return String(reflecting: String(prefix)) + (truncated || prefix.endIndex != text.endIndex ? "…" : "")
	}

	private static func checkDeadline(_ deadline: ContinuousClock.Instant) throws {
		try Task.checkCancellation()
		if ContinuousClock.now >= deadline { throw TextToolError.message("Regular expression matching timed out.") }
	}

	private static func regexError(_ status: Int32, regex: inout regex_t) -> TextToolError {
		var description = [CChar](repeating: 0, count: 256)
		regerror(status, &regex, &description, description.count)
		return .message("ERE: \(description.withUnsafeBufferPointer { String(cString: $0.baseAddress!) })")
	}
}
