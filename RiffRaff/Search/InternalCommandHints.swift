import AppKit
import Foundation

/// Provides discoverable hint bars and interactive example rows for `@`-commands.
enum InternalCommandHints {
	struct CommandChip: Identifiable, Equatable {
		let name: String
		let insertionText: String
		let isActive: Bool

		var id: String { name }
		var label: String { "@\(name)" }
	}

	struct FooterHint: Equatable {
		let category: String
		let chips: [CommandChip]
		let syntaxTip: String?
	}

	private static let featuredCommands: [(name: String, appendsSpace: Bool)] = [
		("days", true),
		("hours", true),
		("convert", true),
		("colour", true),
		("password", false),
		("dns", true),
		("ports", false),
		("git", true),
		("procs", false),
		("prefs", false),
		("help", false)
	]

	private static let dateGroup: [(name: String, appendsSpace: Bool)] = [
		("seconds", true),
		("minutes", true),
		("hours", true),
		("days", true),
		("weeks", true),
		("months", true),
		("years", true),
		("cent", true),
		("mill", true),
		("baktun", true)
	]

	private static let networkGroup: [(name: String, appendsSpace: Bool)] = [
		("network", false),
		("ip", false),
		("dns", true),
		("dig", true),
		("whois", true),
		("ping", true),
		("ports", false),
		("cert", true),
		("http", true)
	]

	private static let conversionGroup: [(name: String, appendsSpace: Bool)] = [
		("uuid", false),
		("hash", true),
		("base64", true),
		("urlencode", true),
		("json", true),
		("timestamp", true)
	]

	private static let textGroup: [(name: String, appendsSpace: Bool)] = [
		("password", false),
		("colour", true),
		("convert", true),
		("regex", true),
		("diff", true)
	]

	private static let developerGroup: [(name: String, appendsSpace: Bool)] = [
		("git", true),
		("ssh", true),
		("which", true),
		("man", true)
	]

	private static let systemGroup: [(name: String, appendsSpace: Bool)] = [
		("disk", false),
		("eject", false),
		("displays", false),
		("audio", false),
		("memory", false),
		("battery", false),
		("procs", false),
		("process", true)
	]

	private static let launcherGroup: [(name: String, appendsSpace: Bool)] = [
		("help", false),
		("prefs", false),
		("recent", false),
		("frequent", false),
		("procs", false),
		("process", true),
		("workflow", true),
		("uptime", false)
	]

	/// Builds the bottom hint bar for the active `@`-command query.
	static func footer(for internalQuery: String) -> FooterHint {
		let name = internalQuery
			.split(maxSplits: 1, whereSeparator: \.isWhitespace)
			.first?
			.lowercased() ?? ""

		if let unit = DateCalculator.Unit.parse(name) {
			let activeCanonical: String = switch unit {
			case .centuries: "cent"
			case .millennia: "mill"
			case .kin, .uinal, .tun, .katun, .baktun, .pictun: "baktun"
			default: unit.rawValue
			}
			let tip = unit.isSubDay
				? "Timezones: UTC · CET · UTC+2 · Berlin · in New York · Tokyo  |  Calendars: scandinavian · english · orthodox · in norway"
				: "Calendars: scandinavian · english · central european · western european · north american · orthodox · (nordic) · in norway"
			return FooterHint(
				category: "Dates",
				chips: makeChips(dateGroup, active: activeCanonical),
				syntaxTip: tip
			)
		}

		if NetworkToolQuery.commands.contains(where: { $0.name == name }) {
			return FooterHint(category: "Network", chips: makeChips(networkGroup, active: name), syntaxTip: nil)
		}
		if ConversionToolQuery.commands.contains(where: { $0.name == name }) || name == "file" {
			return FooterHint(category: "Tools", chips: makeChips(conversionGroup, active: name), syntaxTip: nil)
		}
		if TextToolQuery.commands.contains(where: { $0.name == name }) {
			let active = name == "color" ? "colour" : name
			return FooterHint(category: "Text & Units", chips: makeChips(textGroup, active: active), syntaxTip: nil)
		}
		if DeveloperToolQuery.commands.contains(where: { $0.name == name }) {
			return FooterHint(category: "Developer", chips: makeChips(developerGroup, active: name), syntaxTip: nil)
		}
		if SystemToolQuery.commands.contains(where: { $0.name == name }) {
			return FooterHint(category: "System", chips: makeChips(systemGroup, active: name), syntaxTip: nil)
		}
		if ["help", "prefs", "recent", "frequent", "procs", "process", "workflow", "uptime", "reload", "reindex", "sleep", "hide-others", "kill-all", "quit"].contains(name) {
			return FooterHint(category: "Launcher", chips: makeChips(launcherGroup, active: name), syntaxTip: nil)
		}

		return FooterHint(
			category: "@ Commands",
			chips: makeChips(featuredCommands, active: name),
			syntaxTip: "Type any @ command to filter, or pick one above  •  @help opens the full guide"
		)
	}

	/// Builds selectable example hint rows shown beneath empty or incomplete `@days` / `@hours` / etc. queries.
	static func dateExampleItems(
		command: String,
		unit: DateCalculator.Unit,
		argument: String,
		icon: NSImage
	) -> [LauncherItem] {
		let trimmed = argument.trimmingCharacters(in: .whitespacesAndNewlines)
		let lower = trimmed.lowercased()
		let parts = lower.split(maxSplits: 1, whereSeparator: \.isWhitespace).map(String.init)
		let firstWord = parts.first ?? ""
		let rest = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""

		let examples: [(example: String, detail: String)]
		if firstWord == "since" || firstWord == "until" || firstWord == "till" || firstWord == "to" {
			let prep = firstWord
			let candidates: [(example: String, detail: String)] = unit.isSubDay ? [
				("\(prep) 12:00 UTC", "Clock time with timezone (UTC, CET, UTC+2)"),
				("\(prep) 13:30 in Berlin", "City or country timezone (swallows “in”, “at”, “of”)"),
				("\(prep) xmas in norway", "Regional holiday + country timezone combined"),
				("\(prep) midnight", "Relative clock targets: midnight, noon, tomorrow"),
				("\(prep) scandinavian xmas", "Inline calendar modifier (scandinavian, english, orthodox)")
			] : [
				("\(prep) xmas", "Named holiday (follows your Holiday Calendar setting)"),
				("\(prep) scandinavian xmas", "24 Dec — inline calendar modifier"),
				("\(prep) english xmas", "25 Dec — inline calendar modifier"),
				("\(prep) orthodox easter", "Orthodox Easter (also supports easter (orthodox))"),
				("\(prep) xmas in norway", "Country modifier (in norway, in england, in canada)"),
				("\(prep) 21st September", "Natural dates: 12th of April, June 2 2023, 2023-06-02")
			]
			if rest.isEmpty {
				examples = candidates
			} else {
				let filtered = candidates.filter {
					FuzzyMatcher.score(query: rest, candidate: $0.example) != nil
						|| $0.detail.localizedCaseInsensitiveContains(rest)
				}
				examples = filtered.isEmpty ? Array(candidates.prefix(4)) : filtered
			}
		} else {
			switch unit {
			case .seconds, .minutes, .hours:
				examples = [
					("since 12:00 UTC", "Clock time with timezone (UTC, CET, UTC+2, Berlin, New York)"),
					("since 13:30 in Berlin", "City or country timezone (swallows “in”, “at”, “of”)"),
					("until xmas in norway", "Regional holiday + country timezone combined"),
					("until midnight", "Relative targets: midnight, noon, tomorrow, friday")
				]
			case .centuries, .millennia:
				examples = [
					("1776", "Bare year or calendar date since/until"),
					("since 1900-01-01", "ISO, dotted (01.01.1900), or natural dates"),
					("1776 to 2026", "Range between two dates or years")
				]
			case .kin, .uinal, .tun, .katun, .baktun, .pictun:
				examples = [
					("2012-12-21", "Since Baktun 13 (kin 1d, uinal 20d, tun 360d, katun 7,200d, baktun 144,000d)"),
					("since unix epoch", "Historical epochs: unix epoch, y2k, moon landing, baktun 13"),
					("until scandinavian xmas", "Named holidays & inline calendar modifiers")
				]
			default:
				examples = [
					("until xmas", "Named holiday (follows your Holiday Calendar setting)"),
					("until scandinavian xmas", "Inline calendar: scandinavian, english, central european, orthodox"),
					("until orthodox easter", "Moveable feast or parenthetical: easter (orthodox), xmas (nordic)"),
					("until xmas in norway", "Country modifier: in norway, in england, in germany, in canada"),
					("since 21st September", "Natural dates: 12th of April, June 2 2023, 2023-06-02"),
					("2023-06-02 to 2026-12-15", "Range between two dates (“from … to …” or “between … and …”)")
				]
			}
		}

		return examples.enumerated().map { index, entry in
			LauncherItem(
				id: "date:example:\(unit.rawValue):\(index):\(entry.example)",
				kind: .utility(.searchInternal("\(command) \(entry.example)")),
				title: "@\(command) \(entry.example)",
				subtitle: "\(entry.detail)  •  ↩ Try",
				url: nil,
				uti: nil,
				score: 1300 - Double(index),
				icon: icon,
				matchClass: 2
			)
		}
	}

	private static func makeChips(_ entries: [(name: String, appendsSpace: Bool)], active: String) -> [CommandChip] {
		entries.map { entry in
			CommandChip(
				name: entry.name,
				insertionText: entry.appendsSpace ? "@\(entry.name) " : "@\(entry.name)",
				isActive: entry.name == active
			)
		}
	}
}
