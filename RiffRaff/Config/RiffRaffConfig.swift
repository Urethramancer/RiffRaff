import AppKit
import Carbon
import Foundation

/// Keyboard shortcut represented using Carbon virtual key code and modifier mask.
nonisolated struct HotKeyShortcut: Codable, Equatable, Sendable {
	var keyCode: UInt32
	var modifiers: UInt32

	static let defaultHotKey = HotKeyShortcut(
		keyCode: UInt32(kVK_Space),
		modifiers: UInt32(optionKey)
	)

	/// Human-readable representation such as "⌥ Space".
	var displayString: String {
		var parts: [String] = []
		if modifiers & UInt32(controlKey) != 0 { parts.append("⌃") }
		if modifiers & UInt32(optionKey) != 0 { parts.append("⌥") }
		if modifiers & UInt32(shiftKey) != 0 { parts.append("⇧") }
		if modifiers & UInt32(cmdKey) != 0 { parts.append("⌘") }
		parts.append(Self.keyName(for: keyCode))
		return parts.joined(separator: " ")
	}

	/// Converts AppKit modifier flags into Carbon event modifier flags.
	static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
		var carbon: UInt32 = 0
		if flags.contains(.command) { carbon |= UInt32(cmdKey) }
		if flags.contains(.option) { carbon |= UInt32(optionKey) }
		if flags.contains(.control) { carbon |= UInt32(controlKey) }
		if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
		return carbon
	}

	private static func keyName(for keyCode: UInt32) -> String {
		switch Int(keyCode) {
		case kVK_Space: return "Space"
		case kVK_Return: return "Return"
		case kVK_Tab: return "Tab"
		case kVK_Escape: return "Esc"
		case kVK_Delete: return "Delete"
		case kVK_ANSI_A: return "A"
		case kVK_ANSI_B: return "B"
		case kVK_ANSI_C: return "C"
		case kVK_ANSI_D: return "D"
		case kVK_ANSI_E: return "E"
		case kVK_ANSI_F: return "F"
		case kVK_ANSI_G: return "G"
		case kVK_ANSI_H: return "H"
		case kVK_ANSI_I: return "I"
		case kVK_ANSI_J: return "J"
		case kVK_ANSI_K: return "K"
		case kVK_ANSI_L: return "L"
		case kVK_ANSI_M: return "M"
		case kVK_ANSI_N: return "N"
		case kVK_ANSI_O: return "O"
		case kVK_ANSI_P: return "P"
		case kVK_ANSI_Q: return "Q"
		case kVK_ANSI_R: return "R"
		case kVK_ANSI_S: return "S"
		case kVK_ANSI_T: return "T"
		case kVK_ANSI_U: return "U"
		case kVK_ANSI_V: return "V"
		case kVK_ANSI_W: return "W"
		case kVK_ANSI_X: return "X"
		case kVK_ANSI_Y: return "Y"
		case kVK_ANSI_Z: return "Z"
		case kVK_ANSI_0: return "0"
		case kVK_ANSI_1: return "1"
		case kVK_ANSI_2: return "2"
		case kVK_ANSI_3: return "3"
		case kVK_ANSI_4: return "4"
		case kVK_ANSI_5: return "5"
		case kVK_ANSI_6: return "6"
		case kVK_ANSI_7: return "7"
		case kVK_ANSI_8: return "8"
		case kVK_ANSI_9: return "9"
		case kVK_ANSI_Slash: return "/"
		case kVK_ANSI_Period: return "."
		case kVK_ANSI_Comma: return ","
		case kVK_ANSI_Semicolon: return ";"
		case kVK_ANSI_Minus: return "-"
		case kVK_ANSI_Equal: return "="
		case kVK_ANSI_Grave: return "`"
		case kVK_F1: return "F1"
		case kVK_F2: return "F2"
		case kVK_F3: return "F3"
		case kVK_F4: return "F4"
		case kVK_F5: return "F5"
		case kVK_F6: return "F6"
		case kVK_F7: return "F7"
		case kVK_F8: return "F8"
		case kVK_F9: return "F9"
		case kVK_F10: return "F10"
		case kVK_F11: return "F11"
		case kVK_F12: return "F12"
		default: return "Key(\(keyCode))"
		}
	}
}

/// Supported action kinds for keyword-triggered commands.
nonisolated enum KeywordActionKind: String, Codable, CaseIterable, Identifiable, Sendable {
	case urlTemplate = "url_template"
	case shellCommand = "shell_command"
	case launchApp = "launch_app"

	var id: String { rawValue }

	var displayName: String {
		switch self {
		case .urlTemplate: return "URL Template"
		case .shellCommand: return "Shell Command"
		case .launchApp: return "Launch Application"
		}
	}
}

/// User-configurable shortcut triggered when a query starts with a keyword.
nonisolated struct KeywordRule: Codable, Identifiable, Equatable, Sendable {
	var id: UUID
	var keyword: String
	var title: String
	var actionKind: KeywordActionKind
	var template: String
	var browserBundleID: String?
	var arguments: [String]
	var runInTerminal: Bool

	init(
		id: UUID = UUID(),
		keyword: String,
		title: String,
		actionKind: KeywordActionKind,
		template: String,
		browserBundleID: String? = nil,
		arguments: [String] = [],
		runInTerminal: Bool = false
	) {
		self.id = id
		self.keyword = keyword
		self.title = title
		self.actionKind = actionKind
		self.template = template
		self.browserBundleID = browserBundleID
		self.arguments = arguments
		self.runInTerminal = runInTerminal
	}

	private static let queryValueAllowed: CharacterSet = {
		var set = CharacterSet.urlQueryAllowed
		set.remove(charactersIn: "&+=?/#")
		return set
	}()

	/// Expands `{query}` (URL-encoded) and `{raw}` (unencoded) placeholders in the template.
	func expandedTarget(rawQuery: String) -> String {
		let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
		let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: Self.queryValueAllowed) ?? trimmed
		return template
			.replacingOccurrences(of: "{query}", with: encoded)
			.replacingOccurrences(of: "{raw}", with: trimmed)
	}

	/// Expands `{url}`, `{query}`, and `{raw}` placeholders in extra launch arguments.
	func resolvedArguments(target: String, rawQuery: String) -> [String] {
		let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
		let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: Self.queryValueAllowed) ?? trimmed
		return arguments.map { arg in
			arg.replacingOccurrences(of: "{url}", with: target)
				.replacingOccurrences(of: "{query}", with: encoded)
				.replacingOccurrences(of: "{raw}", with: trimmed)
		}
	}
}

/// Command available when a directory (optionally containing marker files) is selected.
nonisolated struct DirectoryCommandRule: Codable, Identifiable, Equatable, Sendable {
	var id: UUID
	var name: String
	var markerFiles: [String]
	var command: String
	var runInTerminal: Bool

	init(
		id: UUID = UUID(),
		name: String,
		markerFiles: [String] = [],
		command: String,
		runInTerminal: Bool = false
	) {
		self.id = id
		self.name = name
		self.markerFiles = markerFiles
		self.command = command
		self.runInTerminal = runInTerminal
	}

	/// Returns true when `markerFiles` is empty or at least one marker exists inside `directoryURL`.
	func matchesDirectory(at directoryURL: URL, fileManager: FileManager = .default) -> Bool {
		guard !markerFiles.isEmpty else { return true }
		return markerFiles.contains { marker in
			fileManager.fileExists(atPath: directoryURL.appendingPathComponent(marker).path)
		}
	}
}

/// Root configuration persisted to Application Support.
nonisolated struct RiffRaffConfig: Codable, Equatable, Sendable {
	var hotKey: HotKeyShortcut
	var maxResults: Int
	var applicationDirectories: [String]
	var keywords: [KeywordRule]
	var directoryCommands: [DirectoryCommandRule]

	static let defaultConfig = RiffRaffConfig(
		hotKey: .defaultHotKey,
		maxResults: 12,
		applicationDirectories: [
			"/Applications",
			"/System/Applications",
			"/System/Applications/Utilities",
			"~/Applications"
		],
		keywords: [
			KeywordRule(
				keyword: "g",
				title: "Search Google",
				actionKind: .urlTemplate,
				template: "https://www.google.com/search?q={query}"
			),
			KeywordRule(
				keyword: "d",
				title: "Search DuckDuckGo",
				actionKind: .urlTemplate,
				template: "https://duckduckgo.com/?q={query}"
			),
			KeywordRule(
				keyword: "gh",
				title: "Search GitHub",
				actionKind: .urlTemplate,
				template: "https://github.com/search?q={query}"
			),
			KeywordRule(
				keyword: "sh",
				title: "Run Shell Command",
				actionKind: .shellCommand,
				template: "{raw}",
				runInTerminal: false
			)
		],
		directoryCommands: [
			DirectoryCommandRule(
				name: "Build with Creo",
				markerFiles: ["fiat"],
				command: "creo"
			),
			DirectoryCommandRule(
				name: "Go Build",
				markerFiles: ["go.mod"],
				command: "go build ./..."
			),
			DirectoryCommandRule(
				name: "Go Test",
				markerFiles: ["go.mod"],
				command: "go test ./..."
			),
			DirectoryCommandRule(
				name: "Swift Build",
				markerFiles: ["Package.swift"],
				command: "swift build"
			),
			DirectoryCommandRule(
				name: "Make",
				markerFiles: ["Makefile", "makefile", "GNUmakefile"],
				command: "make"
			),
			DirectoryCommandRule(
				name: "Cargo Build",
				markerFiles: ["Cargo.toml"],
				command: "cargo build"
			),
			DirectoryCommandRule(
				name: "NPM Build",
				markerFiles: ["package.json"],
				command: "npm run build"
			),
			DirectoryCommandRule(
				name: "Git Status",
				markerFiles: [".git"],
				command: "git status -s"
			)
		]
	)
}
