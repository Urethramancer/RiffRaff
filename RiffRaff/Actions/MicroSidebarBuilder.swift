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
	private let feedback: LauncherFeedback
	private let faviconService: SiteFaviconService?
	private let onOpenSettings: (SettingsTab) -> Void
	private let onOpenHelp: () -> Void
	private let onReloadConfig: () -> Void
	private let onReindex: () -> Void
	private let onSearchInternal: (String) -> Void
	private let onConversion: (ConversionRequest) -> Void
	private let onNetwork: (NetworkRequest) -> Void
	private let onInspectPort: (PortBinding) -> Void
	private let onSystemAction: (SystemAction) -> Void
	private let onTextTool: (TextToolRequest) -> Void
	private let onDeveloperAction: (DeveloperAction) -> Void

	init(
		configStore: ConfigStore,
		alternativeApps: AlternativeAppsService,
		commandRunner: CommandRunnerService,
		usageTracker: UsageTracker,
		processTracker: LaunchedProcessTracker? = nil,
		clipboardHistory: ClipboardHistoryService? = nil,
		workflowRunner: WorkflowRunnerService? = nil,
		feedback: LauncherFeedback = LauncherFeedback(),
		faviconService: SiteFaviconService? = nil,
		onOpenSettings: @escaping (SettingsTab) -> Void = { _ in },
		onOpenHelp: @escaping () -> Void = {},
		onReloadConfig: @escaping () -> Void = {},
		onReindex: @escaping () -> Void = {},
		onSearchInternal: @escaping (String) -> Void = { _ in },
		onConversion: @escaping (ConversionRequest) -> Void = { _ in },
		onNetwork: @escaping (NetworkRequest) -> Void = { _ in },
		onInspectPort: @escaping (PortBinding) -> Void = { _ in },
		onSystemAction: @escaping (SystemAction) -> Void = { _ in },
		onTextTool: @escaping (TextToolRequest) -> Void = { _ in },
		onDeveloperAction: @escaping (DeveloperAction) -> Void = { _ in }
	) {
		self.configStore = configStore
		self.alternativeApps = alternativeApps
		self.commandRunner = commandRunner
		self.usageTracker = usageTracker
		self.processTracker = processTracker
		self.clipboardHistory = clipboardHistory
		self.workflowRunner = workflowRunner
		self.feedback = feedback
		self.faviconService = faviconService
		self.onOpenSettings = onOpenSettings
		self.onOpenHelp = onOpenHelp
		self.onReloadConfig = onReloadConfig
		self.onReindex = onReindex
		self.onSearchInternal = onSearchInternal
		self.onConversion = onConversion
		self.onNetwork = onNetwork
		self.onInspectPort = onInspectPort
		self.onSystemAction = onSystemAction
		self.onTextTool = onTextTool
		self.onDeveloperAction = onDeveloperAction
	}

	func buildActions(
		for item: LauncherItem,
		webSearchTerms: String? = nil,
		editShell: @escaping (String) -> Void = { _ in },
		browseGit: @escaping (LauncherItem) -> Void = { _ in },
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

				if let runningApp = processTracker?.runningApplication(forAppURL: url),
				   let identity = AppInstance(runningApp) {
					rawActions += appActions(for: identity, name: item.title)
				}
			}

		case .runningApp(let identity):
			rawActions += appActions(for: identity, name: item.title)
			rawActions.append(MicroSidebarAction(id: "app-activate:\(identity.pid)", title: "Activate \(item.title)",
				subtitle: nil, icon: item.icon, shortcutNumber: nil, shortcutHint: "↩", section: .actions) {
				executePrimary(item: item, dismissPanel: dismissPanel)
			})
			if let url = identity.bundleURL {
				rawActions.append(revealAction(for: url, dismissPanel: dismissPanel))
				rawActions.append(copyPathAction(for: url))
			}

		case .systemProcess(let snapshot):
			var values = [("PID", String(snapshot.identity.pid)), ("Details", snapshot.details)]
			if let path = snapshot.path { values.insert(("Path", path), at: 1) }
			for (label, value) in values {
				rawActions.append(MicroSidebarAction(id: "copy:process:\(label)", title: "Copy \(label)",
					subtitle: nil, icon: symbolIcon("doc.on.doc"), shortcutNumber: nil,
					shortcutHint: label == "PID" ? "↩" : nil, section: .actions) {
					alternativeApps.copyString(value)
				})
			}

		case .shellHistory(let executable):
			rawActions.append(MicroSidebarAction(id: item.id, title: "Edit Shell Command",
				subtitle: nil, icon: item.icon, shortcutNumber: nil, shortcutHint: "↩", section: .actions) {
				editShell(executable)
			})

		case .file:
			if let url = item.url {
				let matchingWorkflows = orderedWorkflows().filter { $0.matchesFile(at: url) }
				for workflow in matchingWorkflows {
					rawActions += workflowActions(workflow, targetURL: url)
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
				let now = Date()
				let matchedCommands = commandRunner.matchingCommandEvidence(for: url, rules: configStore.config.directoryCommands).sorted { a, b in
					if a.0.hasFilters != b.0.hasFilters { return a.0.hasFilters }
					let aScore = usageTracker.scoreBonus(for: "directory-command:\(a.0.id)", now: now)
					let bScore = usageTracker.scoreBonus(for: "directory-command:\(b.0.id)", now: now)
					if aScore != bScore { return aScore > bScore }
					if a.0.name != b.0.name { return a.0.name < b.0.name }
					return a.0.id.uuidString < b.0.id.uuidString
				}
				for (rule, evidence) in matchedCommands {
					rawActions.append(
						MicroSidebarAction(
							id: "cmd:\(rule.id.uuidString):\(url.path)",
							title: rule.name,
							subtitle: "\(rule.command)\n\(url.path)\n\(rule.runInTerminal ? "Terminal" : "In-App Output")  •  \(evidence.isEmpty ? "All folders" : evidence.joined(separator: "  •  "))",
							icon: symbolIcon("hammer.fill"),
							shortcutNumber: nil,
							shortcutHint: nil,
							section: .directoryCommands
						) {
							usageTracker.recordUse(for: "directory-command:\(rule.id)")
							commandRunner.run(command: rule.command, in: url, runInTerminal: rule.runInTerminal)
							if rule.runInTerminal {
								dismissPanel()
							}
						}
					)
				}

				let matchingWorkflows = orderedWorkflows().filter { $0.matchesDirectory(at: url) }
				for workflow in matchingWorkflows {
					rawActions += workflowActions(workflow, targetURL: url)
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
						alternativeApps.open(url)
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
			rawActions += workflowActions(rule, targetURL: item.url, argument: argument, isPrimary: true)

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
					title: "Run \(rule.displayTitle)",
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
				let workingDir = item.url ?? configStore.config.resolvedShellWorkingDirectory()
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
			case .openSettings(let tab):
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
						onOpenSettings(tab)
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
			case .webSearch where webSearchTerms != nil:
				break // Search engine visibility is handled by the configured sidebar list.
			case .sleepMac, .reindex, .searchInternal, .hideOthers, .killAll, .conversion, .network, .inspectPort, .system, .textTool, .developer, .webSearch, .openWebURL:
				let title = if case .inspectPort = utility { "Inspect Process" } else { item.title }
				rawActions.append(MicroSidebarAction(id: item.id, title: title, subtitle: item.subtitle,
					icon: item.icon, shortcutNumber: nil, shortcutHint: "↩", section: .actions) {
					executePrimary(item: item, dismissPanel: dismissPanel)
				})
			case .copyToolText:
				rawActions.append(MicroSidebarAction(id: "copy:" + item.id, title: "Copy \(item.title)", subtitle: nil,
					icon: symbolIcon("doc.on.doc"), shortcutNumber: nil, shortcutHint: "↩", section: .actions) {
					executePrimary(item: item, dismissPanel: dismissPanel)
				})
			case .whichResult(let url):
				rawActions.append(copyPathAction(for: url))
				rawActions.append(revealAction(for: url, dismissPanel: dismissPanel))
			case .showProcesses, .invalidPreferences, .informational:
				break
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

		if let terms = webSearchTerms {
			for engine in configStore.config.searchEngines where engine.showInSidebar != false {
				guard let url = engine.searchURL(for: terms) else { continue }
				let engineIcon = faviconService?.cachedIcon(for: engine) ?? symbolIcon("globe")
				rawActions.append(MicroSidebarAction(id: "web-engine:\(engine.id)", title: engine.displayTitle,
					subtitle: url.host, icon: engineIcon, shortcutNumber: nil, shortcutHint: nil, section: .searchEngines) {
					executeKeyword(rule: engine, rawArgument: terms, expandedTarget: url.absoluteString, overrideBrowserID: nil)
					dismissPanel()
				})
			}
		}

		let link: String?
		switch item.kind {
		case .clipboardEntry(let entry): link = entry.text
		case .keywordAction(let rule, _, let target) where rule.actionKind == .urlTemplate: link = target
		default: link = nil
		}
		if let link, let url = NetworkToolQuery.httpURL(link) {
			rawActions.append(MicroSidebarAction(id: "http-preview", title: "Preview HTTP Response",
				subtitle: url.host, icon: symbolIcon("globe"), shortcutNumber: nil,
				shortcutHint: nil, section: .actions) {
				onNetwork(.http(method: "GET", url: url))
			})
		}
		if [.application, .file, .directory].contains(item.kind), item.url?.isFileURL == true {
			rawActions.append(MicroSidebarAction(id: "git-context", title: "Inspect Git Worktree",
				subtitle: nil, icon: symbolIcon("point.3.connected.trianglepath.dotted"), shortcutNumber: nil,
				shortcutHint: "⌘⇧G", section: .actions) {
				browseGit(item)
			})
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
				|| action.id == "git-context"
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

	private func appActions(for instance: AppInstance, name: String) -> [MicroSidebarAction] {
		guard let app = instance.resolve(), instance.pid != ProcessInfo.processInfo.processIdentifier else { return [] }
		var actions: [MicroSidebarAction] = []
		if app.activationPolicy == .regular && !app.isHidden {
			actions.append(MicroSidebarAction(id: "app-hide:\(instance.pid)", title: "Hide \(name)",
				subtitle: nil, icon: symbolIcon("eye.slash"), shortcutNumber: nil, shortcutHint: "⌘H", section: .actions) {
				if let live = instance.resolve() {
					feedback.show(live.hide() ? "\(name): Hide request accepted" : "\(name): Hide request declined")
				} else {
					feedback.show("\(name) has exited.")
				}
			})
		}
		for force in [false, true] {
			actions.append(MicroSidebarAction(id: force ? "app-force-quit:\(instance.pid)" : "app-quit:\(instance.pid)",
				title: force ? "Force Quit \(name)" : "Quit \(name)", subtitle: "PID \(instance.pid)",
				icon: symbolIcon(force ? "exclamationmark.octagon" : "xmark.circle"), shortcutNumber: nil,
				shortcutHint: force ? "⌘K" : "⌘Q", section: .actions) {
				let requiresConfirmation = force ? configStore.config.confirmAppForceQuit : configStore.config.confirmAppQuit
				if requiresConfirmation {
					let title = force ? "Force quit" : "Quit"
					feedback.confirm("\(title) \(name) (\(instance.pid))?") {
						feedback.requestExit(for: [instance], force: force)
					}
				} else {
					feedback.requestExit(for: [instance], force: force)
				}
			})
		}
		return actions
	}

	private func confirmBulkExit() {
		guard let processTracker else { return }
		let apps = processTracker.liveTrackedApps()
		guard !apps.isEmpty else {
			feedback.show("No apps started by Riff-Raff are still running.")
			return
		}
		let targets = apps.compactMap(AppInstance.init)
		let names = apps.map { "\($0.localizedName ?? "App") (\($0.processIdentifier))" }
		feedback.confirm((["Force quit these apps?"] + names).joined(separator: "\n")) {
			let live = Set(processTracker.liveTrackedApps().compactMap(AppInstance.init))
			let remaining = LaunchedProcessTracker.revalidatedTargets(targets, tracked: processTracker.launchedInstances, live: live)
			guard !remaining.isEmpty else {
				feedback.show("The selected apps have already exited.")
				return
			}
			feedback.requestExit(for: remaining, force: true)
		}
	}

	func executePrimary(item: LauncherItem, editShell: (String) -> Void = { _ in }, dismissPanel: @escaping () -> Void) {
		switch item.kind {
		case .runningApp(let identity):
			if let app = identity.resolve() {
				if app.activate() { dismissPanel() }
			} else {
				feedback.show("\(item.title) has exited.")
			}
		case .application, .file, .directory:
			if let url = item.url {
				usageTracker.recordUse(for: url.path)
				alternativeApps.open(url)
				dismissPanel()
			}
		case .steamGame:
			if let url = item.url {
				usageTracker.recordUse(for: url.absoluteString)
				alternativeApps.open(url)
				dismissPanel()
			}
		case .clipboardEntry(let entry):
			clipboardHistory?.copyEntry(entry)
			dismissPanel()
		case .workflowAction(let rule, let argument):
			workflowRunner?.run(workflow: rule, targetURL: item.url, queryArgument: argument)
		case .runningCommand(let info):
			processTracker?.terminateCommand(id: info.id)
		case .systemProcess(let snapshot):
			alternativeApps.copyString(String(snapshot.identity.pid))
		case .shellHistory(let executable):
			editShell(executable)
		case .shellCommand(let command):
			guard !command.isEmpty else { return }
			let workingDir = item.url ?? configStore.config.resolvedShellWorkingDirectory()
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
			case .webSearch(let rule, let terms, let url):
				executeKeyword(rule: rule, rawArgument: terms, expandedTarget: url.absoluteString, overrideBrowserID: nil)
				dismissPanel()
			case .openWebURL(let applicationURL):
				guard let url = item.url else { return }
				alternativeApps.open(url, withApplicationAt: applicationURL) { [feedback] error in
					if error == nil {
						dismissPanel()
					} else {
						feedback.show("Riff-Raff couldn’t open the URL in that browser.")
					}
				}
			case .openSettings(let tab):
				onOpenSettings(tab)
			case .openHelp:
				onOpenHelp()
			case .quitApp:
				NSApp.terminate(nil)
			case .reloadConfig:
				onReloadConfig()
			case .sleepDisplay:
				dismissPanel()
				runSystemUtility("/usr/bin/pmset", arguments: ["displaysleepnow"])
			case .sleepMac:
				dismissPanel()
				runSystemUtility("/usr/bin/pmset", arguments: ["sleepnow"])
			case .hideOthers:
				let count = processTracker?.hideOtherApps() ?? 0
				feedback.show(count == 1 ? "Hidden 1 app." : "Hidden \(count) apps.")
			case .killAll:
				confirmBulkExit()
			case .reindex:
				onReindex()
			case .searchInternal(let command):
				onSearchInternal(command)
			case .conversion(let request):
				onConversion(request)
			case .network(let request):
				onNetwork(request)
			case .inspectPort(let port):
				onInspectPort(port)
			case .system(let action):
				onSystemAction(action)
			case .textTool(let request):
				onTextTool(request)
			case .copyToolText(let result, _):
				let copied = alternativeApps.copyString(result)
				feedback.show(copied ? "Copied to the clipboard." : "Riff-Raff couldn’t copy the result.")
			case .developer(let action):
				onDeveloperAction(action)
			case .whichResult(let url):
				let copied = alternativeApps.copyString(url.path)
				feedback.show(copied ? "Path copied to the clipboard." : "Riff-Raff couldn’t copy the path.")
			case .showProcesses, .invalidPreferences, .informational:
				break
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
		usageTracker.recordUse(for: "keyword:\(rule.id)")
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

	private func orderedWorkflows() -> [WorkflowRule] {
		let now = Date()
		return configStore.config.workflows.sorted {
			let a = usageTracker.scoreBonus(for: "workflow:\($0.id)", now: now)
			let b = usageTracker.scoreBonus(for: "workflow:\($1.id)", now: now)
			if a != b { return a > b }
			if $0.name != $1.name { return $0.name < $1.name }
			return $0.id.uuidString < $1.id.uuidString
		}
	}

	private func workflowActions(
		_ workflow: WorkflowRule, targetURL: URL? = nil, argument: String = "", isPrimary: Bool = false
	) -> [MicroSidebarAction] {
		[
			MicroSidebarAction(id: "wf-run:\(workflow.id)", title: "Run \(workflow.name)",
				subtitle: "\(workflow.steps.count) steps", icon: symbolIcon("flowchart"), shortcutNumber: nil,
				shortcutHint: isPrimary ? "↩" : nil, section: .workflows) {
				workflowRunner?.run(workflow: workflow, targetURL: targetURL, queryArgument: argument)
			},
			MicroSidebarAction(id: "wf-preview:\(workflow.id)", title: "Preview Workflow",
				subtitle: workflow.name, icon: symbolIcon("list.bullet.rectangle"), shortcutNumber: nil,
				shortcutHint: nil, section: .workflows) {
				workflowRunner?.preview(workflow: workflow, targetURL: targetURL, queryArgument: argument)
			}
		]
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
