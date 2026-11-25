import AppKit
import Foundation

/// Builds the keyboard-first micro-sidebar action list for the currently selected item.
struct MicroSidebarBuilder {
	private let configStore: ConfigStore
	private let alternativeApps: AlternativeAppsService
	private let commandRunner: CommandRunnerService
	private let usageTracker: UsageTracker
	private let onOpenSettings: () -> Void
	private let onReloadConfig: () -> Void

	init(
		configStore: ConfigStore,
		alternativeApps: AlternativeAppsService,
		commandRunner: CommandRunnerService,
		usageTracker: UsageTracker,
		onOpenSettings: @escaping () -> Void = {},
		onReloadConfig: @escaping () -> Void = {}
	) {
		self.configStore = configStore
		self.alternativeApps = alternativeApps
		self.commandRunner = commandRunner
		self.usageTracker = usageTracker
		self.onOpenSettings = onOpenSettings
		self.onReloadConfig = onReloadConfig
	}

	func buildActions(
		for item: LauncherItem,
		dismissPanel: @escaping () -> Void
	) -> [MicroSidebarAction] {
		var rawActions: [MicroSidebarAction] = []

		switch item.kind {
		case .application:
			if let url = item.url {
				rawActions.append(
					MicroSidebarAction(
						id: "launch:\(url.path)",
						title: "Launch \(item.title)",
						subtitle: "Open application",
						icon: item.icon,
						shortcutNumber: nil,
						shortcutHint: "↩",
						section: .actions
					) {
						usageTracker.recordUse(for: url.path)
						alternativeApps.open(url)
						dismissPanel()
					}
				)
				rawActions.append(revealAction(for: url, dismissPanel: dismissPanel))
				rawActions.append(copyPathAction(for: url))
			}

		case .file:
			if let url = item.url {
				let registered = alternativeApps.registeredApplications(for: url)
				for app in registered.prefix(6) {
					rawActions.append(
						MicroSidebarAction(
							id: "open-with:\(app.id)",
							title: app.isDefault ? "\(app.name) (Default)" : app.name,
							subtitle: app.isDefault ? "Default opener" : "Alternative opener",
							icon: app.icon,
							shortcutNumber: nil,
							shortcutHint: app.isDefault ? "↩" : nil,
							section: .openWith
						) {
							usageTracker.recordUse(for: url.path)
							alternativeApps.open(url, withApplicationAt: app.url)
							dismissPanel()
						}
					)
				}
				rawActions.append(quickLookAction(for: url))
				rawActions.append(revealAction(for: url, dismissPanel: dismissPanel))
				rawActions.append(copyPathAction(for: url))
			}

		case .directory:
			if let url = item.url {
				let matchedCommands = commandRunner.matchingCommands(
					for: url,
					rules: configStore.config.directoryCommands
				)
				for rule in matchedCommands {
					rawActions.append(
						MicroSidebarAction(
							id: "cmd:\(rule.id.uuidString):\(url.path)",
							title: rule.name,
							subtitle: rule.command,
							icon: symbolIcon("hammer.fill"),
							shortcutNumber: nil,
							shortcutHint: nil,
							section: .commands
						) {
							usageTracker.recordUse(for: url.path)
							commandRunner.run(command: rule.command, in: url, runInTerminal: rule.runInTerminal)
							if rule.runInTerminal {
								dismissPanel()
							}
						}
					)
				}

				rawActions.append(
					MicroSidebarAction(
						id: "term:\(url.path)",
						title: "Open in Terminal",
						subtitle: "cd \(url.lastPathComponent)",
						icon: symbolIcon("terminal"),
						shortcutNumber: nil,
						shortcutHint: "⌘T",
						section: .commands
					) {
						usageTracker.recordUse(for: url.path)
						commandRunner.openInTerminal(directoryURL: url)
						dismissPanel()
					}
				)

				let registered = alternativeApps.registeredApplications(for: url)
				for app in registered.prefix(4) {
					rawActions.append(
						MicroSidebarAction(
							id: "dir-open:\(app.id)",
							title: app.isDefault ? "\(app.name) (Default)" : app.name,
							subtitle: "Open folder",
							icon: app.icon,
							shortcutNumber: nil,
							shortcutHint: app.isDefault ? "↩" : nil,
							section: .openWith
						) {
							usageTracker.recordUse(for: url.path)
							alternativeApps.open(url, withApplicationAt: app.url)
							dismissPanel()
						}
					)
				}

				rawActions.append(copyPathAction(for: url))
			}

		case .keywordAction(let rule, let rawArgument, let expandedTarget):
			rawActions.append(
				MicroSidebarAction(
					id: "kw-exec:\(rule.id.uuidString)",
					title: "Run \(rule.title)",
					subtitle: expandedTarget,
					icon: item.icon,
					shortcutNumber: nil,
					shortcutHint: "↩",
					section: .actions
				) {
					executeKeyword(rule: rule, rawArgument: rawArgument, expandedTarget: expandedTarget, overrideBrowserID: nil)
					if rule.actionKind != .shellCommand || rule.runInTerminal {
						dismissPanel()
					}
				}
			)

			if rule.actionKind == .urlTemplate {
				for browser in configStore.installedBrowsers.prefix(6) {
					let icon = NSWorkspace.shared.icon(forFile: browser.url.path)
					icon.size = NSSize(width: 20, height: 20)
					rawActions.append(
						MicroSidebarAction(
							id: "kw-browser:\(browser.bundleID)",
							title: "Open in \(browser.name)",
							subtitle: rule.browserBundleID == browser.bundleID ? "Configured browser" : nil,
							icon: icon,
							shortcutNumber: nil,
							shortcutHint: nil,
							section: .browsers
						) {
							executeKeyword(
								rule: rule,
								rawArgument: rawArgument,
								expandedTarget: expandedTarget,
								overrideBrowserID: browser.bundleID
							)
							dismissPanel()
						}
					)
				}

				rawActions.append(
					MicroSidebarAction(
						id: "kw-copy-url",
						title: "Copy Expanded URL",
						subtitle: expandedTarget,
						icon: symbolIcon("doc.on.doc"),
						shortcutNumber: nil,
						shortcutHint: "⌘C",
						section: .actions
					) {
						alternativeApps.copyString(expandedTarget)
					}
				)
			}

		case .utility(let utility):
			switch utility {
			case .calculator(let expression, let result):
				rawActions.append(
					MicroSidebarAction(
						id: "copy:calc-result",
						title: "Copy Result (\(result))",
						subtitle: expression,
						icon: symbolIcon("doc.on.doc"),
						shortcutNumber: nil,
						shortcutHint: "↩",
						section: .actions
					) {
						alternativeApps.copyString(result)
						dismissPanel()
					}
				)
				rawActions.append(
					MicroSidebarAction(
						id: "copy:calc-full",
						title: "Copy Equation",
						subtitle: "\(expression) = \(result)",
						icon: symbolIcon("equal.square"),
						shortcutNumber: nil,
						shortcutHint: nil,
						section: .actions
					) {
						alternativeApps.copyString("\(expression) = \(result)")
						dismissPanel()
					}
				)
			case .openSettings:
				rawActions.append(
					MicroSidebarAction(
						id: "util:open-settings",
						title: "Open Settings",
						subtitle: nil,
						icon: symbolIcon("gearshape"),
						shortcutNumber: nil,
						shortcutHint: "⌘,",
						section: .actions
					) {
						onOpenSettings()
					}
				)
			case .reloadConfig:
				rawActions.append(
					MicroSidebarAction(
						id: "util:reload-config",
						title: "Reload Configuration",
						subtitle: nil,
						icon: symbolIcon("arrow.clockwise"),
						shortcutNumber: nil,
						shortcutHint: "↩",
						section: .actions
					) {
						onReloadConfig()
						dismissPanel()
					}
				)
			case .sleepDisplay:
				rawActions.append(
					MicroSidebarAction(
						id: "util:sleep-display",
						title: "Sleep Display",
						subtitle: "pmset displaysleepnow",
						icon: symbolIcon("display"),
						shortcutNumber: nil,
						shortcutHint: "↩",
						section: .actions
					) {
						dismissPanel()
						runSystemUtility("/usr/bin/pmset", arguments: ["displaysleepnow"])
					}
				)
			case .sleepMac:
				rawActions.append(
					MicroSidebarAction(
						id: "util:sleep-mac",
						title: "Sleep Mac",
						subtitle: "pmset sleepnow",
						icon: symbolIcon("moon.fill"),
						shortcutNumber: nil,
						shortcutHint: "↩",
						section: .actions
					) {
						dismissPanel()
						runSystemUtility("/usr/bin/pmset", arguments: ["sleepnow"])
					}
				)
			}
		}

		// Order actions by SidebarSection.allCases so flat keyboard navigation matches visual groups
		let orderedActions = SidebarSection.allCases.flatMap { section in
			rawActions.filter { $0.section == section }
		}

		// Assign direct keyboard shortcuts ⌘1...⌘9 sequentially
		return orderedActions.enumerated().map { index, action in
			let number = index < 9 ? index + 1 : nil
			return MicroSidebarAction(
				id: action.id,
				title: action.title,
				subtitle: action.subtitle,
				icon: action.icon,
				shortcutNumber: number,
				shortcutHint: action.shortcutHint,
				section: action.section,
				perform: action.perform
			)
		}
	}

	func executePrimary(item: LauncherItem, dismissPanel: @escaping () -> Void) {
		switch item.kind {
		case .application, .file, .directory:
			if let url = item.url {
				usageTracker.recordUse(for: url.path)
				alternativeApps.open(url)
				dismissPanel()
			}
		case .keywordAction(let rule, let rawArgument, let expandedTarget):
			executeKeyword(rule: rule, rawArgument: rawArgument, expandedTarget: expandedTarget, overrideBrowserID: nil)
			if rule.actionKind != .shellCommand || rule.runInTerminal {
				dismissPanel()
			}
		case .utility(let utility):
			switch utility {
			case .calculator(_, let result):
				alternativeApps.copyString(result)
				dismissPanel()
			case .openSettings:
				onOpenSettings()
			case .reloadConfig:
				onReloadConfig()
				dismissPanel()
			case .sleepDisplay:
				dismissPanel()
				runSystemUtility("/usr/bin/pmset", arguments: ["displaysleepnow"])
			case .sleepMac:
				dismissPanel()
				runSystemUtility("/usr/bin/pmset", arguments: ["sleepnow"])
			}
		}
	}

	private func runSystemUtility(_ executablePath: String, arguments: [String]) {
		let process = Process()
		process.executableURL = URL(fileURLWithPath: executablePath)
		process.arguments = arguments
		try? process.run()
	}

	private func executeKeyword(
		rule: KeywordRule,
		rawArgument: String,
		expandedTarget: String,
		overrideBrowserID: String?
	) {
		let resolvedArgs = rule.resolvedArguments(target: expandedTarget, rawQuery: rawArgument)

		switch rule.actionKind {
		case .urlTemplate:
			let browserID = overrideBrowserID ?? rule.browserBundleID
			alternativeApps.openURLString(expandedTarget, browserBundleID: browserID, arguments: resolvedArgs)

		case .shellCommand:
			let home = FileManager.default.homeDirectoryForCurrentUser
			commandRunner.run(command: expandedTarget, in: home, runInTerminal: rule.runInTerminal)

		case .launchApp:
			let expandedPath = NSString(string: expandedTarget).expandingTildeInPath
			let appURL = URL(fileURLWithPath: expandedPath)
			alternativeApps.open(appURL, arguments: resolvedArgs)
		}
	}

	private func revealAction(for url: URL, dismissPanel: @escaping () -> Void) -> MicroSidebarAction {
		MicroSidebarAction(
			id: "reveal:\(url.path)",
			title: "Reveal in Finder",
			subtitle: nil,
			icon: symbolIcon("folder"),
			shortcutNumber: nil,
			shortcutHint: "⌘R",
			section: .actions
		) {
			alternativeApps.revealInFinder(url)
			dismissPanel()
		}
	}

	private func copyPathAction(for url: URL) -> MicroSidebarAction {
		MicroSidebarAction(
			id: "copy:\(url.path)",
			title: "Copy Path",
			subtitle: nil,
			icon: symbolIcon("doc.on.doc"),
			shortcutNumber: nil,
			shortcutHint: "⌘C",
			section: .actions
		) {
			alternativeApps.copyPath(url)
		}
	}

	private func quickLookAction(for url: URL) -> MicroSidebarAction {
		MicroSidebarAction(
			id: "ql:\(url.path)",
			title: "Quick Look",
			subtitle: nil,
			icon: symbolIcon("eye"),
			shortcutNumber: nil,
			shortcutHint: "⌘Y",
			section: .actions
		) {
			alternativeApps.previewQuickLook(url)
		}
	}

	private func symbolIcon(_ name: String) -> NSImage {
		let img = NSImage(systemSymbolName: name, accessibilityDescription: nil) ?? NSImage()
		img.size = NSSize(width: 18, height: 18)
		return img
	}
}
