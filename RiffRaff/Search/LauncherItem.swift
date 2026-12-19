import AppKit
import Foundation

enum SettingsTab: String, CaseIterable {
	case general, search, keywords, commands, workflows, shell

	var title: String { rawValue.capitalized }
}

/// Built-in utility or inline calculation action.
enum UtilityAction: Equatable {
	case calculator(expression: String, result: String)
	case webSearch(rule: KeywordRule, terms: String, url: URL)
	case openWebURL(applicationURL: URL?)
	case openSettings(SettingsTab)
	case openHelp
	case quitApp
	case reloadConfig
	case sleepDisplay
	case sleepMac
	case reindex
	case searchInternal(String)
	case informational
	case conversion(ConversionRequest)
	case network(NetworkRequest)
	case inspectPort(PortBinding)
	case system(SystemAction)
	case textTool(TextToolRequest)
	case copyToolText(String, colour: ColourValue?)
	case developer(DeveloperAction)
	case whichResult(URL)
	case showProcesses
	case invalidPreferences
	case hideOthers
	case killAll
	case clearClipboardHistory
}

/// Kind of item displayed in the launcher results list.
enum LauncherItemKind: Equatable {
	case application
	case file
	case directory
	case steamGame(appID: String)
	case clipboardEntry(ClipboardEntry)
	case keywordAction(rule: KeywordRule, rawArgument: String, expandedTarget: String)
	case workflowAction(rule: WorkflowRule, argument: String)
	case shellCommand(command: String)
	case shellHistory(executable: String)
	case runningCommand(LaunchedCommandInfo)
	case runningApp(AppInstance)
	case systemProcess(ProcessSnapshot)
	case utility(UtilityAction)
}

/// Unified search or browse result shown in the main launcher list.
struct LauncherItem: Identifiable, Equatable {
	let id: String
	let kind: LauncherItemKind
	let title: String
	let subtitle: String
	let url: URL?
	let uti: String?
	let score: Double
	let matchClass: Int
	let icon: NSImage
	let isExcluded: Bool
	let details: String?

	init(
		id: String,
		kind: LauncherItemKind,
		title: String,
		subtitle: String,
		url: URL?,
		uti: String?,
		score: Double,
		icon: NSImage,
		isExcluded: Bool = false,
		matchClass: Int = 1,
		details: String? = nil
	) {
		self.id = id
		self.kind = kind
		self.title = title
		self.subtitle = subtitle
		self.url = url
		self.uti = uti
		self.score = score
		self.matchClass = matchClass
		self.icon = icon
		self.isExcluded = isExcluded
		self.details = details
	}

	nonisolated static func ranksBefore(_ lhs: LauncherItem, _ rhs: LauncherItem) -> Bool {
		if lhs.matchClass != rhs.matchClass { return lhs.matchClass > rhs.matchClass }
		if lhs.score != rhs.score { return lhs.score > rhs.score }
		return lhs.id < rhs.id
	}

	static func == (lhs: LauncherItem, rhs: LauncherItem) -> Bool {
		lhs.id == rhs.id
			&& lhs.kind == rhs.kind
			&& lhs.title == rhs.title
			&& lhs.subtitle == rhs.subtitle
			&& lhs.url == rhs.url
			&& lhs.uti == rhs.uti
			&& lhs.score == rhs.score
			&& lhs.matchClass == rhs.matchClass
			&& lhs.isExcluded == rhs.isExcluded
			&& lhs.details == rhs.details
	}
}

/// Active routing mode derived from the current search input.
enum QueryMode: Equatable {
	case empty
	case search
	case webURL(URL)
	case clipboardHistory(filter: String)
	case keyword(rule: KeywordRule, argument: String)
	case path(directoryURL: URL, filterPrefix: String)
	case shellCommand(command: String)
	case internalCommand(query: String)

	var badgeTitle: String? {
		switch self {
		case .empty, .search, .webURL:
			return nil
		case .clipboardHistory:
			return "Clipboard"
		case .keyword(let rule, _):
			return rule.keyword
		case .path:
			return "Path"
		case .shellCommand:
			return "Shell"
		case .internalCommand:
			return "@"
		}
	}

	var historyCategory: InputHistoryCategory? {
		switch self {
		case .empty: return nil
		case .internalCommand: return .atCommands
		case .shellCommand: return .shellCommands
		case .keyword: return .keywords
		case .path: return .paths
		case .webURL: return .webURLs
		case .search: return .searches
		case .clipboardHistory: return .clipboardQueries
		}
	}
}

/// Logical grouping inside the micro-sidebar.
enum SidebarSection: String, CaseIterable {
	case searchEngines = "Search Engines"
	case directoryCommands = "Directory Commands"
	case workflows = "Workflows"
	case commands = "Commands"
	case openWith = "Open With"
	case browsers = "Open in Browser"
	case actions = "Actions"
}

/// Keyboard-activatable action displayed in the micro-sidebar.
struct MicroSidebarAction: Identifiable {
	let id: String
	let title: String
	let subtitle: String?
	let icon: NSImage
	let shortcutNumber: Int?
	let shortcutHint: String?
	let section: SidebarSection
	let perform: () -> Void
}
