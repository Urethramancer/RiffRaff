import AppKit
import Foundation

/// Built-in utility or inline calculation action.
enum UtilityAction: Equatable {
	case calculator(expression: String, result: String)
	case openSettings
	case reloadConfig
	case sleepDisplay
	case sleepMac
}

/// Kind of item displayed in the launcher results list.
enum LauncherItemKind: Equatable {
	case application
	case file
	case directory
	case keywordAction(rule: KeywordRule, rawArgument: String, expandedTarget: String)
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
	let icon: NSImage

	static func == (lhs: LauncherItem, rhs: LauncherItem) -> Bool {
		lhs.id == rhs.id
			&& lhs.kind == rhs.kind
			&& lhs.title == rhs.title
			&& lhs.subtitle == rhs.subtitle
			&& lhs.url == rhs.url
			&& lhs.uti == rhs.uti
			&& lhs.score == rhs.score
	}
}

/// Active routing mode derived from the current search input.
enum QueryMode: Equatable {
	case empty
	case search
	case keyword(rule: KeywordRule, argument: String)
	case path(directoryURL: URL, filterPrefix: String)

	var badgeTitle: String? {
		switch self {
		case .empty, .search:
			return nil
		case .keyword(let rule, _):
			return rule.keyword
		case .path:
			return "Path"
		}
	}
}

/// Logical grouping inside the micro-sidebar.
enum SidebarSection: String, CaseIterable {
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
