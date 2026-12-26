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

	private static let functionKeys = [
		kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
		kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
	].map(UInt32.init)

	/// Accepts a function key on its own or a key with a shortcut modifier.
	static func recording(keyCode: UInt32, flags: NSEvent.ModifierFlags) -> Self? {
		let modifiers = carbonModifiers(from: flags)
		guard modifiers != 0 || functionKeys.contains(keyCode) else { return nil }
		return Self(keyCode: keyCode, modifiers: modifiers)
	}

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
		if let index = functionKeys.firstIndex(of: keyCode) { return "F\(index + 1)" }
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
	var searchQuery: String? = nil
	var showInSidebar: Bool? = nil

	init(
		id: UUID = UUID(),
		keyword: String,
		title: String,
		actionKind: KeywordActionKind,
		template: String,
		browserBundleID: String? = nil,
		arguments: [String] = [],
		runInTerminal: Bool = false,
		searchQuery: String? = nil,
		showInSidebar: Bool? = nil
	) {
		self.id = id
		self.keyword = keyword
		self.title = title
		self.actionKind = actionKind
		self.template = template
		self.browserBundleID = browserBundleID
		self.arguments = arguments
		self.runInTerminal = runInTerminal
		self.searchQuery = searchQuery
		self.showInSidebar = showInSidebar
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
		return targetTemplate
			.replacingOccurrences(of: "{query}", with: encoded)
			.replacingOccurrences(of: "{raw}", with: trimmed)
	}

	var targetTemplate: String {
		guard actionKind == .urlTemplate, let searchQuery else { return template }
		let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
		let parameters = query.hasPrefix("?") ? query.dropFirst() : query[...]
		return template.trimmingCharacters(in: .whitespacesAndNewlines) + "?" + parameters
	}

	var searchFields: (url: String, query: String)? {
		guard actionKind == .urlTemplate else { return nil }
		if let searchQuery { return (template, searchQuery) }
		guard let separator = template.firstIndex(of: "?"), !template.contains("#") else { return nil }
		let url = String(template[..<separator])
		let query = String(template[template.index(after: separator)...])
		guard !Self.hasSearchPlaceholder(url), Self.hasSearchPlaceholder(query),
			Self.webSearchURL(template: template, query: "example") != nil else { return nil }
		return (url, query)
	}

	var isSearchEngine: Bool {
		actionKind == .urlTemplate && (searchQuery != nil || Self.webSearchURL(template: template, query: "example") != nil)
	}

	var displayTitle: String {
		if !title.isEmpty { return title }
		if let host = searchURL(for: "example")?.host { return "Search \(host)" }
		return keyword.isEmpty ? "New Keyword" : keyword
	}

	func searchURL(for terms: String) -> URL? {
		guard actionKind == .urlTemplate else { return nil }
		if let searchQuery {
			guard !keyword.isEmpty, keyword.allSatisfy(\.isLetter),
				!template.contains("?"), !template.contains("#"), !Self.hasSearchPlaceholder(template),
				Self.hasSearchPlaceholder(searchQuery) else { return nil }
		}
		return Self.webSearchURL(template: targetTemplate, query: terms)
	}

	private static func hasSearchPlaceholder(_ template: String) -> Bool {
		template.contains("{query}") || template.contains("{raw}")
	}

	/// Returns a browser-search URL with the configured query placeholders filled in.
	static func webSearchURL(template: String, query: String) -> URL? {
		let template = template.trimmingCharacters(in: .whitespacesAndNewlines)
		let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
		guard hasSearchPlaceholder(template), !query.isEmpty,
			let encoded = query.addingPercentEncoding(withAllowedCharacters: queryValueAllowed),
			let target = URLComponents(string: template.replacingOccurrences(of: "{query}", with: encoded)
				.replacingOccurrences(of: "{raw}", with: query)),
			let host = target.host, !host.isEmpty,
			target.user == nil, target.password == nil,
			["http", "https"].contains(target.scheme?.lowercased() ?? "") else { return nil }
		return target.url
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
	var requireAllMarkers: Bool
	var command: String
	var runInTerminal: Bool
	var directoryNames: [String]? = nil
	var childFileExtensions: [String]? = nil

	enum CodingKeys: String, CodingKey {
		case id, name, markerFiles, requireAllMarkers, command, runInTerminal
		case directoryNames, childFileExtensions
	}

	init(
		id: UUID = UUID(),
		name: String,
		markerFiles: [String] = [],
		requireAllMarkers: Bool = false,
		command: String,
		runInTerminal: Bool = false,
		directoryNames: [String]? = nil,
		childFileExtensions: [String]? = nil
	) {
		self.id = id
		self.name = name
		self.markerFiles = markerFiles
		self.requireAllMarkers = requireAllMarkers
		self.command = command
		self.runInTerminal = runInTerminal
		self.directoryNames = directoryNames
		self.childFileExtensions = childFileExtensions
	}

	init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		id = try container.decode(UUID.self, forKey: .id)
		name = try container.decode(String.self, forKey: .name)
		markerFiles = try container.decode([String].self, forKey: .markerFiles)
		requireAllMarkers = try container.decodeIfPresent(Bool.self, forKey: .requireAllMarkers) ?? false
		command = try container.decode(String.self, forKey: .command)
		runInTerminal = try container.decode(Bool.self, forKey: .runInTerminal)
		directoryNames = try container.decodeIfPresent([String].self, forKey: .directoryNames)
		childFileExtensions = try container.decodeIfPresent([String].self, forKey: .childFileExtensions)
	}

	var hasFilters: Bool {
		!markerFiles.isEmpty || !(directoryNames ?? []).isEmpty || !(childFileExtensions ?? []).isEmpty
	}

	func matchesDirectory(at directoryURL: URL, fileManager: FileManager = .default) -> Bool {
		matchEvidence(at: directoryURL, fileManager: fileManager) != nil
	}

	/// Returns the evidence for each populated filter group, or nil when a group fails.
	func matchEvidence(at directoryURL: URL, fileManager: FileManager = .default) -> [String]? {
		var evidence: [String] = []
		let directoryName = directoryURL.lastPathComponent
		if let directoryNames, !directoryNames.isEmpty {
			guard directoryNames.contains(where: { $0.caseInsensitiveCompare(directoryName) == .orderedSame }) else { return nil }
			evidence.append("Folder: \(directoryName)")
		}

		let extensions = (childFileExtensions ?? []).map {
			$0.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
		}
		let entries = !extensions.isEmpty || markerFiles.contains(where: { $0.hasPrefix("*.") })
			? (try? fileManager.contentsOfDirectory(atPath: directoryURL.path))?.sorted() ?? []
			: []
		func childFile(withExtension ext: String, visibleOnly: Bool = true) -> String? {
			guard !ext.isEmpty else { return nil }
			return entries.first { entry in
				guard !entry.hasPrefix("."), (entry as NSString).pathExtension.lowercased() == ext else { return false }
				var isDirectory: ObjCBool = false
				let url = directoryURL.appendingPathComponent(entry)
				return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
					&& (!visibleOnly || (try? url.resourceValues(forKeys: [.isHiddenKey]).isHidden) != true)
			}
		}

		if !extensions.isEmpty {
			guard let found = extensions.lazy.compactMap({ childFile(withExtension: $0) }).first else { return nil }
			evidence.append("File: \(found)")
		}
		if !markerFiles.isEmpty {
			let found: [String] = markerFiles.compactMap { marker in
				if marker.hasPrefix("*.") {
					return childFile(withExtension: String(marker.dropFirst(2)).lowercased(), visibleOnly: false)
				}
				return fileManager.fileExists(atPath: directoryURL.appendingPathComponent(marker).path) ? marker : nil
			}
			guard requireAllMarkers ? found.count == markerFiles.count : !found.isEmpty else { return nil }
			evidence.append("Markers: \(found.joined(separator: ", "))")
		}
		return evidence
	}
}

/// Action kind for a single step inside a multi-step workflow.
nonisolated enum WorkflowStepKind: String, Codable, CaseIterable, Identifiable, Sendable {
	case shellCommand = "shell_command"
	case openURL = "open_url"
	case launchApp = "launch_app"
	case copyToClipboard = "copy_to_clipboard"
	case revealInFinder = "reveal_in_finder"

	var id: String { rawValue }

	var displayName: String {
		switch self {
		case .shellCommand: return "Run Shell Command"
		case .openURL: return "Open URL"
		case .launchApp: return "Launch App"
		case .copyToClipboard: return "Copy to Clipboard"
		case .revealInFinder: return "Reveal in Finder"
		}
	}
}

/// Single sequential step in a `WorkflowRule`.
nonisolated struct WorkflowStep: Codable, Identifiable, Equatable, Sendable {
	var id: UUID
	var kind: WorkflowStepKind
	var value: String
	var runInTerminal: Bool
	var workingDirectory: String? = nil
	var timeoutSeconds: Double? = nil
	var continueOnError: Bool? = nil

	init(
		id: UUID = UUID(),
		kind: WorkflowStepKind = .shellCommand,
		value: String = "",
		runInTerminal: Bool = false,
		workingDirectory: String? = nil,
		timeoutSeconds: Double? = nil,
		continueOnError: Bool? = nil
	) {
		self.id = id
		self.kind = kind
		self.value = value
		self.runInTerminal = runInTerminal
		self.workingDirectory = workingDirectory
		self.timeoutSeconds = timeoutSeconds
		self.continueOnError = continueOnError
	}
}

/// Trigger context for a workflow.
nonisolated enum WorkflowTriggerKind: String, Codable, CaseIterable, Identifiable, Sendable {
	case keyword = "keyword"
	case directory = "directory"
	case file = "file"
	case both = "both"

	var id: String { rawValue }

	var displayName: String {
		switch self {
		case .keyword: return "Keyword"
		case .directory: return "Folder Action"
		case .file: return "File Action"
		case .both: return "File & Folder"
		}
	}
}

/// Multi-step user-defined workflow triggered by keyword or file/folder selection.
nonisolated struct WorkflowRule: Codable, Identifiable, Equatable, Sendable {
	var id: UUID
	var name: String
	var triggerKind: WorkflowTriggerKind
	var keyword: String
	var markerFiles: [String]
	var steps: [WorkflowStep]

	init(
		id: UUID = UUID(),
		name: String,
		triggerKind: WorkflowTriggerKind = .directory,
		keyword: String = "",
		markerFiles: [String] = [],
		steps: [WorkflowStep] = []
	) {
		self.id = id
		self.name = name
		self.triggerKind = triggerKind
		self.keyword = keyword
		self.markerFiles = markerFiles
		self.steps = steps
	}

	func matchesDirectory(at directoryURL: URL, fileManager: FileManager = .default) -> Bool {
		guard triggerKind == .directory || triggerKind == .both else { return false }
		guard !markerFiles.isEmpty else { return true }
		return markerFiles.contains { marker in
			fileManager.fileExists(atPath: directoryURL.appendingPathComponent(marker).path)
		}
	}

	func matchesFile(at fileURL: URL) -> Bool {
		guard triggerKind == .file || triggerKind == .both else { return false }
		guard !markerFiles.isEmpty else { return true }
		let fileName = fileURL.lastPathComponent.lowercased()
		let ext = fileURL.pathExtension.lowercased()
		return markerFiles.contains { marker in
			let lower = marker.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
			if lower.hasPrefix("*.") {
				return ext == String(lower.dropFirst(2))
			}
			if lower.hasPrefix(".") {
				return ext == String(lower.dropFirst(1))
			}
			return fileName == lower
		}
	}
}

/// Controls which executables are shown first in shell completion.
nonisolated enum PathCompletionMode: String, Codable, CaseIterable, Identifiable, Sendable {
	case fullPATH, preferNonSystem, hideSystemForShortPrefixes

	var id: Self { self }

	var title: String {
		switch self {
		case .fullPATH: "Full PATH"
		case .preferNonSystem: "Prefer Non-System Tools"
		case .hideSystemForShortPrefixes: "Hide System Tools for Short Prefixes"
		}
	}
}

/// Categories of launcher input that can be stored and recalled with Up/Down.
nonisolated enum InputHistoryCategory: String, Codable, CaseIterable, Identifiable, Sendable {
	case atCommands = "at_commands"
	case shellCommands = "shell_commands"
	case keywords = "keywords"
	case paths = "paths"
	case webURLs = "web_urls"
	case searches = "searches"
	case clipboardQueries = "clipboard_queries"

	var id: String { rawValue }

	var displayName: String {
		switch self {
		case .atCommands: return "@-Commands"
		case .shellCommands: return "Shell Commands (!)"
		case .keywords: return "Keyword Shortcuts"
		case .paths: return "File & Folder Paths"
		case .webURLs: return "Web URLs"
		case .searches: return "Searches & Calculations"
		case .clipboardQueries: return "Clipboard Queries"
		}
	}
}

/// Per-category storage preference and entry limit for launcher input history.
nonisolated struct InputHistoryRule: Codable, Equatable, Sendable {
	var enabled: Bool
	var limit: Int

	static let defaultRule = InputHistoryRule(enabled: true, limit: 50)
}

/// Root configuration persisted to Application Support.
nonisolated struct RiffRaffConfig: Codable, Equatable, Sendable {
	var hotKey: HotKeyShortcut
	var maxResults: Int
	var applicationDirectories: [String]
	var keywords: [KeywordRule]
	var directoryCommands: [DirectoryCommandRule]
	var clipboardHistoryEnabled: Bool
	var clipboardHistoryLimit: Int
	var clipboardKeyword: String
	var includeSteamGames: Bool
	var excludedPathPatterns: [String]
	var workflows: [WorkflowRule]
	var useCustomCommandPath: Bool
	var customCommandPathDirectories: [String]
	var shellWorkingDirectory: String
	var pathCompletionMode: PathCompletionMode
	var uiScalePercent: Int
	var searchFieldScalePercent: Int
	var confirmAppQuit: Bool
	var confirmAppForceQuit: Bool
	var macOSShortcuts: [String: String]
	var webSearchEnabled: Bool
	var inputHistoryLimit: Int
	var inputHistoryRules: [String: InputHistoryRule]
	var calculatorAllowBothDecimalSeparators: Bool
	var holidayTradition: HolidayTradition
	var terminalBundleID: String?

	static let defaultWebSearchTemplate = "https://duckduckgo.com/?q={query}"
	static let defaultInputHistoryLimit = 50
	static let inputHistoryLimits = 0...200
	static let defaultInputHistoryRules: [String: InputHistoryRule] = Dictionary(
		uniqueKeysWithValues: InputHistoryCategory.allCases.map { ($0.rawValue, .defaultRule) }
	)

	init(
		hotKey: HotKeyShortcut,
		maxResults: Int,
		applicationDirectories: [String],
		keywords: [KeywordRule],
		directoryCommands: [DirectoryCommandRule],
		clipboardHistoryEnabled: Bool = true,
		clipboardHistoryLimit: Int = 50,
		clipboardKeyword: String = "cb",
		includeSteamGames: Bool = true,
		excludedPathPatterns: [String] = RiffRaffConfig.defaultExcludedPathPatterns,
		workflows: [WorkflowRule] = [],
		useCustomCommandPath: Bool = false,
		customCommandPathDirectories: [String] = RiffRaffConfig.defaultCustomPathDirectories,
		shellWorkingDirectory: String = "~",
		pathCompletionMode: PathCompletionMode = .fullPATH,
		uiScalePercent: Int = 100,
		searchFieldScalePercent: Int = 100,
		confirmAppQuit: Bool = true,
		confirmAppForceQuit: Bool = true,
		macOSShortcuts: [String: String] = [:],
		webSearchEnabled: Bool = true,
		inputHistoryLimit: Int = RiffRaffConfig.defaultInputHistoryLimit,
		inputHistoryRules: [String: InputHistoryRule] = RiffRaffConfig.defaultInputHistoryRules,
		calculatorAllowBothDecimalSeparators: Bool = false,
		holidayTradition: HolidayTradition = .automatic,
		terminalBundleID: String? = nil
	) {
		self.hotKey = hotKey
		self.maxResults = maxResults
		self.applicationDirectories = applicationDirectories
		self.keywords = keywords
		self.directoryCommands = directoryCommands
		self.clipboardHistoryEnabled = clipboardHistoryEnabled
		self.clipboardHistoryLimit = clipboardHistoryLimit
		self.clipboardKeyword = clipboardKeyword
		self.includeSteamGames = includeSteamGames
		self.excludedPathPatterns = excludedPathPatterns
		self.workflows = workflows
		self.useCustomCommandPath = useCustomCommandPath
		self.customCommandPathDirectories = customCommandPathDirectories
		self.shellWorkingDirectory = shellWorkingDirectory
		self.pathCompletionMode = pathCompletionMode
		self.uiScalePercent = Self.clampedUIScalePercent(uiScalePercent)
		self.searchFieldScalePercent = Self.clampedUIScalePercent(searchFieldScalePercent)
		self.confirmAppQuit = confirmAppQuit
		self.confirmAppForceQuit = confirmAppForceQuit
		self.macOSShortcuts = macOSShortcuts
		self.webSearchEnabled = webSearchEnabled
		self.inputHistoryLimit = Self.clampedInputHistoryLimit(inputHistoryLimit)
		self.inputHistoryRules = inputHistoryRules.mapValues {
			InputHistoryRule(enabled: $0.enabled, limit: Self.clampedInputHistoryLimit($0.limit))
		}
		self.calculatorAllowBothDecimalSeparators = calculatorAllowBothDecimalSeparators
		self.holidayTradition = holidayTradition
		self.terminalBundleID = terminalBundleID
	}

	init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		let defaults = RiffRaffConfig.defaultConfig
		hotKey = try container.decodeIfPresent(HotKeyShortcut.self, forKey: .hotKey) ?? defaults.hotKey
		maxResults = try container.decodeIfPresent(Int.self, forKey: .maxResults) ?? defaults.maxResults
		applicationDirectories = try container.decodeIfPresent([String].self, forKey: .applicationDirectories) ?? defaults.applicationDirectories
		keywords = try container.decodeIfPresent([KeywordRule].self, forKey: .keywords) ?? defaults.keywords
		directoryCommands = try container.decodeIfPresent([DirectoryCommandRule].self, forKey: .directoryCommands) ?? defaults.directoryCommands
		clipboardHistoryEnabled = try container.decodeIfPresent(Bool.self, forKey: .clipboardHistoryEnabled) ?? defaults.clipboardHistoryEnabled
		clipboardHistoryLimit = try container.decodeIfPresent(Int.self, forKey: .clipboardHistoryLimit) ?? defaults.clipboardHistoryLimit
		clipboardKeyword = try container.decodeIfPresent(String.self, forKey: .clipboardKeyword) ?? defaults.clipboardKeyword
		includeSteamGames = try container.decodeIfPresent(Bool.self, forKey: .includeSteamGames) ?? defaults.includeSteamGames
		excludedPathPatterns = try container.decodeIfPresent([String].self, forKey: .excludedPathPatterns) ?? defaults.excludedPathPatterns
		workflows = try container.decodeIfPresent([WorkflowRule].self, forKey: .workflows) ?? defaults.workflows
		useCustomCommandPath = try container.decodeIfPresent(Bool.self, forKey: .useCustomCommandPath) ?? defaults.useCustomCommandPath
		customCommandPathDirectories = try container.decodeIfPresent([String].self, forKey: .customCommandPathDirectories) ?? defaults.customCommandPathDirectories
		shellWorkingDirectory = try container.decodeIfPresent(String.self, forKey: .shellWorkingDirectory) ?? defaults.shellWorkingDirectory
		pathCompletionMode = try container.decodeIfPresent(PathCompletionMode.self, forKey: .pathCompletionMode) ?? .fullPATH
		let rawScale = try container.decodeIfPresent(Int.self, forKey: .uiScalePercent) ?? defaults.uiScalePercent
		uiScalePercent = Self.clampedUIScalePercent(rawScale)
		let rawFieldScale = try container.decodeIfPresent(Int.self, forKey: .searchFieldScalePercent) ?? defaults.searchFieldScalePercent
		searchFieldScalePercent = Self.clampedUIScalePercent(rawFieldScale)
		confirmAppQuit = try container.decodeIfPresent(Bool.self, forKey: .confirmAppQuit) ?? defaults.confirmAppQuit
		confirmAppForceQuit = try container.decodeIfPresent(Bool.self, forKey: .confirmAppForceQuit) ?? defaults.confirmAppForceQuit
		macOSShortcuts = try container.decodeIfPresent([String: String].self, forKey: .macOSShortcuts) ?? [:]
		let legacy = try decoder.container(keyedBy: LegacySearchKey.self)
		let legacyTemplate = try legacy.decodeIfPresent(String.self, forKey: .webSearchTemplate)
		if let enabled = try container.decodeIfPresent(Bool.self, forKey: .webSearchEnabled) {
			webSearchEnabled = enabled
		} else {
			let template = legacyTemplate ?? Self.defaultWebSearchTemplate
			webSearchEnabled = KeywordRule.webSearchURL(template: template, query: "example") != nil
			if webSearchEnabled && (!keywords.isEmpty || legacyTemplate != nil) {
				Self.placeLegacySearchFirst(template, in: &keywords)
			}
		}
		inputHistoryLimit = Self.clampedInputHistoryLimit(
			try container.decodeIfPresent(Int.self, forKey: .inputHistoryLimit) ?? defaults.inputHistoryLimit
		)
		let decodedHistoryRules = try container.decodeIfPresent([String: InputHistoryRule].self, forKey: .inputHistoryRules)
			?? defaults.inputHistoryRules
		inputHistoryRules = decodedHistoryRules.mapValues {
			InputHistoryRule(enabled: $0.enabled, limit: Self.clampedInputHistoryLimit($0.limit))
		}
		calculatorAllowBothDecimalSeparators = try container.decodeIfPresent(
			Bool.self,
			forKey: .calculatorAllowBothDecimalSeparators
		) ?? defaults.calculatorAllowBothDecimalSeparators
		holidayTradition = try container.decodeIfPresent(
			HolidayTradition.self,
			forKey: .holidayTradition
		) ?? defaults.holidayTradition
		let decodedTerminal = try container.decodeIfPresent(String.self, forKey: .terminalBundleID)?
			.trimmingCharacters(in: .whitespacesAndNewlines)
		terminalBundleID = (decodedTerminal?.isEmpty == false) ? decodedTerminal : defaults.terminalBundleID
	}

	private enum LegacySearchKey: String, CodingKey { case webSearchTemplate }

	private static func placeLegacySearchFirst(_ template: String, in rules: inout [KeywordRule]) {
		if let match = rules.firstIndex(where: { $0.actionKind == .urlTemplate && $0.targetTemplate == template }) {
			let rule = rules.remove(at: match)
			rules.insert(rule, at: 0)
		} else {
			let taken = Set(rules.map { $0.keyword.lowercased() })
			var keyword = "web"
			while taken.contains(keyword) { keyword += "x" }
			let host = KeywordRule.webSearchURL(template: template, query: "example")?.host ?? "Web"
			rules.insert(KeywordRule(keyword: keyword, title: "Search \(host)", actionKind: .urlTemplate, template: template), at: 0)
		}
	}

	var searchEngines: [KeywordRule] {
		keywords.filter { $0.searchURL(for: "example") != nil }
	}

	var defaultSearchEngine: KeywordRule? {
		webSearchEnabled ? searchEngines.first : nil
	}

	static func clampedInputHistoryLimit(_ value: Int) -> Int {
		min(max(value, inputHistoryLimits.lowerBound), inputHistoryLimits.upperBound)
	}

	func inputHistoryRule(for category: InputHistoryCategory) -> InputHistoryRule {
		guard let rule = inputHistoryRules[category.rawValue] else { return .defaultRule }
		return InputHistoryRule(
			enabled: rule.enabled,
			limit: Self.clampedInputHistoryLimit(rule.limit)
		)
	}

	mutating func setInputHistoryRule(_ rule: InputHistoryRule, for category: InputHistoryCategory) {
		inputHistoryRules[category.rawValue] = InputHistoryRule(
			enabled: rule.enabled,
			limit: Self.clampedInputHistoryLimit(rule.limit)
		)
	}

	static let supportedUIScalePercents: [Int] = [100, 125, 150, 175, 200, 225, 250]

	static func clampedUIScalePercent(_ percent: Int) -> Int {
		let clamped = min(max(percent, 100), 250)
		let snapped = ((clamped + 12) / 25) * 25
		return min(max(snapped, 100), 250)
	}

	var uiScaleFactor: CGFloat {
		CGFloat(Self.clampedUIScalePercent(uiScalePercent)) / 100.0
	}

	var searchFieldScaleFactor: CGFloat {
		CGFloat(Self.clampedUIScalePercent(searchFieldScalePercent)) / 100.0
	}

	static let defaultCustomPathDirectories: [String] = [
		"/opt/homebrew/bin",
		"/opt/homebrew/sbin",
		"/usr/local/bin",
		"/usr/bin",
		"/bin",
		"/usr/sbin",
		"/sbin",
		"~/.local/bin",
		"~/go/bin"
	]

	/// Returns the ordered list of directories to search for command executables.
	func resolvedCommandPathDirectories(
		environment: [String: String] = ProcessInfo.processInfo.environment
	) -> [String] {
		let rawDirectories: [String]
		if useCustomCommandPath {
			rawDirectories = customCommandPathDirectories
		} else {
			let envPath = environment["PATH"] ?? "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
			rawDirectories = envPath.split(separator: ":").map(String.init)
		}

		var seen = Set<String>()
		var resolved: [String] = []
		for entry in rawDirectories {
			let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
			guard !trimmed.isEmpty else { continue }
			let expanded = NSString(string: trimmed).expandingTildeInPath
			if seen.insert(expanded).inserted {
				resolved.append(expanded)
			}
		}
		return resolved
	}

	/// Returns the `PATH` string to inject into subprocesses when custom `PATH` mode is active.
	func customCommandPathString() -> String? {
		guard useCustomCommandPath else { return nil }
		let dirs = resolvedCommandPathDirectories()
		guard !dirs.isEmpty else { return nil }
		return dirs.joined(separator: ":")
	}

	/// Resolves the configured shell working directory, falling back to `$HOME`.
	func resolvedShellWorkingDirectory(fileManager: FileManager = .default) -> URL {
		let home = fileManager.homeDirectoryForCurrentUser
		let trimmed = shellWorkingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return home }
		let expanded = NSString(string: trimmed).expandingTildeInPath
		var isDir: ObjCBool = false
		if fileManager.fileExists(atPath: expanded, isDirectory: &isDir), isDir.boolValue {
			return URL(fileURLWithPath: expanded, isDirectory: true)
		}
		return home
	}

	static let defaultExcludedPathPatterns: [String] = [
		"**/DerivedData/**",
		"**/Build/Products/**",
		"**/*.xcodeproj/**",
		"**/*.xcworkspace/**"
	]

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
				keyword: "d",
				title: "Search DuckDuckGo",
				actionKind: .urlTemplate,
				template: defaultWebSearchTemplate
			),
			KeywordRule(
				keyword: "g",
				title: "Search Google",
				actionKind: .urlTemplate,
				template: "https://www.google.com/search?q={query}"
			),
			KeywordRule(
				keyword: "you",
				title: "Search YouTube",
				actionKind: .urlTemplate,
				template: "https://www.youtube.com/results?search_query={query}"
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
				name: "Meh Build",
				markerFiles: ["mehkfile", "*.meh"],
				command: "mehc build ."
			),
			DirectoryCommandRule(
				name: "Meh Install",
				markerFiles: ["mehkfile", "*.meh"],
				command: "mehc install ."
			),
			DirectoryCommandRule(
				name: "Meh Tidy",
				markerFiles: ["mehkfile", "*.mod"],
				requireAllMarkers: true,
				command: "mehc tidy ."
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
