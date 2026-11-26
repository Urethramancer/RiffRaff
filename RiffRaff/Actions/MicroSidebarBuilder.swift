import AppKit
import Foundation

/// Builds the keyboard-first micro-sidebar action list for the currently selected item.
struct MicroSidebarBuilder {
	private let configStore: ConfigStore
	private let alternativeApps: AlternativeAppsService
	private let commandRunner: CommandRunnerService
	private let usageTracker: UsageTracker
	private let processTracker: LaunchedProcessTracker?
	private let clipboardHistory: ClipboardHistoryService?
	private let workflowRunner: WorkflowRunnerService?
	private let onOpenSettings: () -> Void
	private let onOpenHelp: () -> Void
	private let onReloadConfig: () -> Void

	init(
		configStore: ConfigStore,
		alternativeApps: AlternativeAppsService,
		commandRunner: CommandRunnerService,
		usageTracker: UsageTracker,
		processTracker: LaunchedProcessTracker? = nil,
		clipboardHistory: ClipboardHistoryService? = nil,
		workflowRunner: WorkflowRunnerService? = nil,
		onOpenSettings: @escaping () -> Void = {},
		onOpenHelp: @escaping () -> Void = {},
		onReloadConfig: @escaping () -> Void = {}
	) {
		self.configStore = configStore
		self.alternativeApps = alternativeApps
		self.commandRunner = commandRunner
		self.usageTracker = usageTracker
		self.processTracker = processTracker
		self.clipboardHistory = clipboardHistory
		self.workflowRunner = workflowRunner
		self.onOpenSettings = onOpenSettings
		self.onOpenHelp = onOpenHelp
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

				if let runningApp = processTracker?.runningApplication(forAppURL: url) {
					rawActions.append(
						MicroSidebarAction(
							id: "app-hide:\(url.path)",
							title: "Hide \(item.title)",
							subtitle: "Running",
							icon: symbolIcon("eye.slash"),
							shortcutNumber: nil,
							shortcutHint: "⌘H",
							section: .actions
						) {
							runningApp.hide()
							dismissPanel()
						}
					)
					rawActions.append(
						MicroSidebarAction(
							id: "app-quit:\(url.path)",
							title: "Quit \(item.title)",
							subtitle: "Terminate gracefully",
							icon: symbolIcon("xmark.circle"),
							shortcutNumber: nil,
							shortcutHint: "⌘Q",
							section: .actions
						) {
							performQuit(app: runningApp, appName: item.title, force: false, dismissPanel: dismissPanel)
						}
					)
					rawActions.append(
						MicroSidebarAction(
							id: "app-force-quit:\(url.path)",
							title: "Force Quit \(item.title)",
							subtitle: "SIGKILL",
							icon: symbolIcon("exclamationmark.octagon"),
							shortcutNumber: nil,
							shortcutHint: "⌘K",
							section: .actions
						) {
							performQuit(app: runningApp, appName: item.title, force: true, dismissPanel: dismissPanel)
						}
					)
				}
			}

		case .file:
			if let url = item.url {
				let matchingWorkflows = configStore.config.workflows.filter { $0.matchesFile(at: url) }
				for workflow in matchingWorkflows {
					rawActions.append(workflowSidebarAction(workflow, targetURL: url, dismissPanel: dismissPanel))
				}

				rawActions.append(
					MicroSidebarAction(
						id: "term-parent:\(url.path)",
						title: "Open Parent in Terminal",
						subtitle: "cd \(url.deletingLastPathComponent().lastPathComponent)",
						icon: symbolIcon("terminal"),
						shortcutNumber: nil,
						shortcutHint: "⌘T",
						section: .commands
					) {
						usageTracker.recordUse(for: url.path)
						commandRunner.openInTerminal(directoryURL: url.deletingLastPathComponent())
						dismissPanel()
					}
				)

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
				rawActions.append(trashAction(for: url, dismissPanel: dismissPanel))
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

				let matchingWorkflows = configStore.config.workflows.filter { $0.matchesDirectory(at: url) }
				for workflow in matchingWorkflows {
					rawActions.append(workflowSidebarAction(workflow, targetURL: url, dismissPanel: dismissPanel))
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

				rawActions.append(revealAction(for: url, dismissPanel: dismissPanel))
				rawActions.append(copyPathAction(for: url))
				rawActions.append(trashAction(for: url, dismissPanel: dismissPanel))
			}

		case .steamGame(let appID):
			if let url = item.url {
				rawActions.append(
					MicroSidebarAction(
						id: "steam-launch:\(appID)",
						title: "Launch \(item.title)",
						subtitle: "steam://rungameid/\(appID)",
						icon: item.icon,
						shortcutNumber: nil,
						shortcutHint: "↩",
						section: .actions
					) {
						usageTracker.recordUse(for: url.absoluteString)
						NSWorkspace.shared.open(url)
						dismissPanel()
					}
				)
			}

		case .clipboardEntry(let entry):
			rawActions.append(
				MicroSidebarAction(
					id: "copy:clip-\(entry.id.uuidString)",
					title: "Copy to Clipboard",
					subtitle: "\(entry.text.count) characters",
					icon: symbolIcon("doc.on.clipboard"),
					shortcutNumber: nil,
					shortcutHint: "↩",
					section: .actions
				) {
					clipboardHistory?.copyEntry(entry)
					dismissPanel()
				}
			)
			rawActions.append(
				MicroSidebarAction(
					id: "clip-delete:\(entry.id.uuidString)",
					title: "Delete Entry",
					subtitle: nil,
					icon: symbolIcon("minus.circle"),
					shortcutNumber: nil,
					shortcutHint: nil,
					section: .actions
				) {
					clipboardHistory?.removeEntry(entry.id)
				}
			)
			rawActions.append(
				MicroSidebarAction(
					id: "clip-clear",
					title: "Clear Clipboard History",
					subtitle: nil,
					icon: symbolIcon("trash"),
					shortcutNumber: nil,
					shortcutHint: nil,
					section: .actions
				) {
					clipboardHistory?.clearHistory()
				}
			)

		case .workflowAction(let rule, let argument):
			rawActions.append(
				MicroSidebarAction(
					id: "wf-run:\(rule.id.uuidString)",
					title: "Run \(rule.name)",
					subtitle: "\(rule.steps.count) steps",
					icon: symbolIcon("flowchart"),
					shortcutNumber: nil,
					shortcutHint: "↩",
					section: .actions
				) {
					workflowRunner?.run(workflow: rule, targetURL: nil, queryArgument: argument)
					let hasInAppShell = rule.steps.contains { $0.kind == .shellCommand && !$0.runInTerminal }
					if !hasInAppShell {
						dismissPanel()
					}
				}
			)

		case .runningCommand(let info):
			rawActions.append(
				MicroSidebarAction(
					id: "cmd-stop:\(info.id.uuidString)",
					title: "Stop Command",
					subtitle: "PID \(info.pid)",
					icon: symbolIcon("stop.circle"),
					shortcutNumber: nil,
					shortcutHint: "↩",
					section: .actions
				) {
					processTracker?.terminateCommand(id: info.id)
				}
			)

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

		case .shellCommand(let command):
			if !command.isEmpty {
				let workingDir = configStore.config.resolvedShellWorkingDirectory()
				rawActions.append(
					MicroSidebarAction(
						id: "shell-run:\(command)",
						title: "Run in Shell Window",
						subtitle: command,
						icon: symbolIcon("terminal.fill"),
						shortcutNumber: nil,
						shortcutHint: "↩",
						section: .commands
					) {
						commandRunner.run(command: command, in: workingDir, runInTerminal: false)
					}
				)
				rawActions.append(
					MicroSidebarAction(
						id: "shell-term:\(command)",
						title: "Run in Terminal.app",
						subtitle: workingDir.path,
						icon: symbolIcon("terminal"),
						shortcutNumber: nil,
						shortcutHint: nil,
						section: .commands
					) {
						commandRunner.run(command: command, in: workingDir, runInTerminal: true)
						dismissPanel()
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
			case .openHelp:
				rawActions.append(
					MicroSidebarAction(
						id: "util:open-help",
						title: "Open Help Guide",
						subtitle: "User guide & keyboard shortcuts",
						icon: symbolIcon("questionmark.circle"),
						shortcutNumber: nil,
						shortcutHint: "↩",
						section: .actions
					) {
						onOpenHelp()
					}
				)
			case .quitApp:
				rawActions.append(
					MicroSidebarAction(
						id: "util:quit-app",
						title: "Quit Riff-Raff",
						subtitle: "Terminate application",
						icon: symbolIcon("power"),
						shortcutNumber: nil,
						shortcutHint: "↩",
						section: .actions
					) {
						NSApp.terminate(nil)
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
			case .runningApps:
				rawActions.append(
					MicroSidebarAction(
						id: "util:running-apps",
						title: "Show Running Apps",
						subtitle: nil,
						icon: symbolIcon("app.badge.checkmark"),
						shortcutNumber: nil,
						shortcutHint: "↩",
						section: .actions
					) {
						dismissPanel()
					}
				)
			case .clearClipboardHistory:
				rawActions.append(
					MicroSidebarAction(
						id: "util:clear-clipboard",
						title: "Clear Clipboard History",
						subtitle: nil,
						icon: symbolIcon("trash"),
						shortcutNumber: nil,
						shortcutHint: "↩",
						section: .actions
					) {
						clipboardHistory?.clearHistory()
						dismissPanel()
					}
				)
			}
		}

		// Order actions by SidebarSection.allCases so flat keyboard navigation matches visual groups
		let orderedActions = SidebarSection.allCases.flatMap { section in
			rawActions.filter { $0.section == section }
		}

		// Assign direct keyboard shortcuts ⌘1...⌘9 sequentially, skipping actions with dedicated shortcuts (⌘H/⌘Q/⌘K).
		var nextNumber = 1
		return orderedActions.map { action in
			let hasDedicatedAppShortcut = action.id.hasPrefix("app-hide:")
				|| action.id.hasPrefix("app-quit:")
				|| action.id.hasPrefix("app-force-quit:")
			let number: Int?
			if !hasDedicatedAppShortcut && nextNumber <= 9 {
				number = nextNumber
				nextNumber += 1
			} else {
				number = nil
			}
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

	private func performQuit(
		app: NSRunningApplication,
		appName: String,
		force: Bool,
		dismissPanel: @escaping () -> Void
	) {
		let shouldConfirm = force ? configStore.config.confirmAppForceQuit : configStore.config.confirmAppQuit
		if shouldConfirm {
			NSApp.activate(ignoringOtherApps: true)
			let alert = NSAlert()
			alert.alertStyle = force ? .warning : .informational
			alert.messageText = force ? "Force Quit \(appName) (SIGKILL)?" : "Quit \(appName)?"
			alert.informativeText = force
				? "Unsaved changes in \(appName) will be lost."
				: "Send a quit request to \(appName)."
			alert.addButton(withTitle: force ? "Force Quit" : "Quit")
			let cancel = alert.addButton(withTitle: "Cancel")
			cancel.keyEquivalent = "\u{1b}"
			guard alert.runModal() == .alertFirstButtonReturn else {
				return
			}
		}
		if force {
			app.forceTerminate()
		} else {
			app.terminate()
		}
		dismissPanel()
	}

	func executePrimary(item: LauncherItem, dismissPanel: @escaping () -> Void) {
		switch item.kind {
		case .application, .file, .directory:
			if let url = item.url {
				usageTracker.recordUse(for: url.path)
				alternativeApps.open(url)
				dismissPanel()
			}
		case .steamGame:
			if let url = item.url {
				usageTracker.recordUse(for: url.absoluteString)
				NSWorkspace.shared.open(url)
				dismissPanel()
			}
		case .clipboardEntry(let entry):
			clipboardHistory?.copyEntry(entry)
			dismissPanel()
		case .workflowAction(let rule, let argument):
			workflowRunner?.run(workflow: rule, targetURL: nil, queryArgument: argument)
			let hasInAppShell = rule.steps.contains { $0.kind == .shellCommand && !$0.runInTerminal }
			if !hasInAppShell {
				dismissPanel()
			}
		case .runningCommand(let info):
			processTracker?.terminateCommand(id: info.id)
		case .shellCommand(let command):
			guard !command.isEmpty else { return }
			let workingDir = configStore.config.resolvedShellWorkingDirectory()
			commandRunner.run(command: command, in: workingDir, runInTerminal: false)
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
			case .openHelp:
				onOpenHelp()
			case .quitApp:
				NSApp.terminate(nil)
			case .reloadConfig:
				onReloadConfig()
				dismissPanel()
			case .sleepDisplay:
				dismissPanel()
				runSystemUtility("/usr/bin/pmset", arguments: ["displaysleepnow"])
			case .sleepMac:
				dismissPanel()
				runSystemUtility("/usr/bin/pmset", arguments: ["sleepnow"])
			case .runningApps:
				dismissPanel()
			case .clearClipboardHistory:
				clipboardHistory?.clearHistory()
				dismissPanel()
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
			let workingDir = configStore.config.resolvedShellWorkingDirectory()
			commandRunner.run(command: expandedTarget, in: workingDir, runInTerminal: rule.runInTerminal)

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

	private func workflowSidebarAction(
		_ workflow: WorkflowRule,
		targetURL: URL,
		dismissPanel: @escaping () -> Void
	) -> MicroSidebarAction {
		MicroSidebarAction(
			id: "wf:\(workflow.id.uuidString):\(targetURL.path)",
			title: workflow.name,
			subtitle: "\(workflow.steps.count) step\(workflow.steps.count == 1 ? "" : "s")",
			icon: symbolIcon("flowchart"),
			shortcutNumber: nil,
			shortcutHint: nil,
			section: .commands
		) {
			usageTracker.recordUse(for: targetURL.path)
			workflowRunner?.run(workflow: workflow, targetURL: targetURL)
			let hasInAppShell = workflow.steps.contains { $0.kind == .shellCommand && !$0.runInTerminal }
			if !hasInAppShell {
				dismissPanel()
			}
		}
	}

	private func trashAction(for url: URL, dismissPanel: @escaping () -> Void) -> MicroSidebarAction {
		MicroSidebarAction(
			id: "trash:\(url.path)",
			title: "Move to Trash",
			subtitle: url.lastPathComponent,
			icon: symbolIcon("trash"),
			shortcutNumber: nil,
			shortcutHint: nil,
			section: .actions
		) {
			NSWorkspace.shared.recycle([url]) { _, error in
				if let error {
					NSLog("RiffRaff: failed to trash %@: %@", url.path, error.localizedDescription)
				}
			}
			dismissPanel()
		}
	}

	private func symbolIcon(_ name: String) -> NSImage {
		let img = NSImage(systemSymbolName: name, accessibilityDescription: nil) ?? NSImage()
		img.size = NSSize(width: 18, height: 18)
		return img
	}
}
