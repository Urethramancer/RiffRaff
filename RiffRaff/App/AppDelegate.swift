import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Application delegate owning core launcher services, status bar menu, hotkey, and windows.
final class AppDelegate: NSObject, NSApplicationDelegate {
	let configStore = ConfigStore()
	let usageTracker = UsageTracker()
	let processTracker = LaunchedProcessTracker()
	let feedback = LauncherFeedback()
	let clipboardHistory = ClipboardHistoryService()
	private(set) lazy var alternativeApps = AlternativeAppsService(processTracker: processTracker)
	private(set) lazy var commandRunner = CommandRunnerService(processTracker: processTracker, configStore: configStore, usageTracker: usageTracker)
	private(set) lazy var workflowRunner = WorkflowRunnerService(
		alternativeApps: alternativeApps,
		commandRunner: commandRunner,
		configStore: configStore,
		usageTracker: usageTracker,
		processTracker: processTracker
	)
	let directorySummary = DirectorySummaryService()

	private(set) lazy var spotlightService = SpotlightSearchService(
		applicationDirectories: configStore.config.applicationDirectories,
		includeSteamGames: configStore.config.includeSteamGames
	)
	private(set) lazy var pathBrowser = PathBrowserService(usageTracker: usageTracker)
	private lazy var operations = LauncherOperations(feedback: feedback, drawer: commandRunner)
	private lazy var textTools = TextToolController(feedback: feedback, operations: operations)
	private lazy var developerTools = DeveloperToolController(feedback: feedback, operations: operations,
		runner: commandRunner, history: usageTracker, config: configStore, router: queryRouter,
		dismiss: { [weak self] in self?.panelController.hide(restorePreviousApp: false) })
	private lazy var systemTools = SystemToolController(config: configStore, router: queryRouter,
		feedback: feedback, operations: operations,
		dismiss: { [weak self] in self?.panelController.hide(restorePreviousApp: false) },
		focusLauncher: {
			NSApp.windows.first(where: { $0 is LauncherPanel && $0.isVisible })?.makeKeyAndOrderFront(nil)
		})
	private let faviconService = SiteFaviconService()
	private(set) lazy var queryRouter = QueryRouter(
		configStore: configStore,
		usageTracker: usageTracker,
		spotlightService: spotlightService,
		pathBrowser: pathBrowser,
		clipboardHistory: clipboardHistory,
		processTracker: processTracker,
		alternativeApps: alternativeApps,
		faviconService: faviconService
	)
	private(set) lazy var sidebarBuilder = MicroSidebarBuilder(
		configStore: configStore,
		alternativeApps: alternativeApps,
		commandRunner: commandRunner,
		usageTracker: usageTracker,
		processTracker: processTracker,
		clipboardHistory: clipboardHistory,
		workflowRunner: workflowRunner,
		feedback: feedback,
		faviconService: faviconService,
		onOpenSettings: { [weak self] tab in
			self?.openSettings(tab)
		},
		onOpenHelp: { [weak self] in
			self?.openHelpFromMenu(nil)
		},
		onReloadConfig: { [weak self] in
			self?.reloadConfigFile(nil)
		},
		onReindex: { [weak self] in
			self?.reindexApplications()
		},
		onSearchInternal: { [weak self] command in
			self?.queryRouter.query = "@\(command)"
		},
		onConversion: { [weak self] request in
			self?.performConversion(request)
		},
		onNetwork: { [weak self] request in
			self?.performNetworkRequest(request)
		},
		onInspectPort: { [weak self] port in
			guard let self else { return }
			if !self.queryRouter.searchProcess(from: port) {
				self.feedback.show("The process has exited or is unavailable. Refresh local ports to check again.")
			}
		},
		onSystemAction: { [weak self] action in
			self?.systemTools.perform(action)
		},
		onTextTool: { [weak self] request in
			self?.textTools.perform(request)
		},
		onDeveloperAction: { [weak self] action in
			self?.developerTools.perform(action)
		}
	)

	let hotKeyManager = HotKeyManager()
	private var panelController: LauncherPanelController!
	private var statusItem: NSStatusItem?
	private let settingsSelection = SettingsSelection()
	private var settingsWindowController: NSWindowController?
	private var helpWindowController: NSWindowController?
	private var onboardingWindowController: NSWindowController?
	private var onboardingCloseObserver: NSObjectProtocol?

	func applicationDidFinishLaunching(_ notification: Notification) {
		NSApp.setActivationPolicy(.accessory)
		queryRouter.onQueryChange = { [weak self] in
			self?.operations.cancel()
			self?.systemTools.cancelDisplayPreview()
		}
		_ = systemTools

		clipboardHistory.configure(
			enabled: configStore.config.clipboardHistoryEnabled,
			limit: configStore.config.clipboardHistoryLimit
		)
		faviconService.onIconUpdated = { [weak self] in
			guard let self, !self.queryRouter.query.isEmpty else { return }
			self.queryRouter.refresh()
		}
		faviconService.sync(rules: configStore.config.keywords)

		hotKeyManager.onTrigger = { [weak self] in
			self?.panelController.toggle()
		}
		let hotKeyRegistered = hotKeyManager.register(configStore.config.hotKey)

		configStore.onHotKeyChanged = { [weak self] shortcut in
			self?.hotKeyManager.register(shortcut) ?? false
		}

		let launcherView = LauncherView(
			configStore: configStore,
			queryRouter: queryRouter,
			sidebarBuilder: sidebarBuilder,
			directorySummary: directorySummary,
			commandRunner: commandRunner,
			processTracker: processTracker,
			feedback: feedback,
			onSizeChange: { [weak self] hasResults, drawerVisible, feedbackVisible in
				self?.panelController.updateSize(hasResults: hasResults, drawerVisible: drawerVisible, feedbackVisible: feedbackVisible)
			},
			onDismiss: { [weak self] restoreFocus in
				self?.panelController.hide(restorePreviousApp: restoreFocus)
			},
			onOpenSettings: { [weak self] in
				self?.openSettingsFromMenu(nil)
			}
		)

		panelController = LauncherPanelController(
			rootView: launcherView,
			commandRunner: commandRunner,
			configStore: configStore,
			feedback: feedback,
			onShow: { [weak self] in
				self?.processTracker.frontmostAtLauncherOpen = NSWorkspace.shared.frontmostApplication.flatMap(AppInstance.init)
			},
			onHide: { [weak self] in
				self?.operations.cancel()
				self?.systemTools.cancelDisplayPreview()
				self?.feedback.show(nil)
				self?.queryRouter.clear()
				self?.directorySummary.clear()
			}
		)

		setupStatusItem()
		queryRouter.refreshShellIndex()

		if configStore.isFirstRun && ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
			showOnboarding(hotKeyRegistered: hotKeyRegistered)
		}
	}

	private func showOnboarding(hotKeyRegistered: Bool) {
		NSApp.activate(ignoringOtherApps: true)

		let view = OnboardingView(
			configStore: configStore,
			initialHotKeyRegistered: hotKeyRegistered
		) { [weak self] in
			self?.onboardingWindowController?.close()
		}
		let hosting = NSHostingController(rootView: view)
		let window = NSWindow(contentViewController: hosting)
		window.title = "Welcome to Riff-Raff"
		window.styleMask = [.titled, .closable]
		window.isReleasedWhenClosed = false
		window.center()

		onboardingCloseObserver = NotificationCenter.default.addObserver(
			forName: NSWindow.willCloseNotification,
			object: window,
			queue: .main
		) { [weak self] _ in
			Task { @MainActor [weak self] in
				if let observer = self?.onboardingCloseObserver {
					NotificationCenter.default.removeObserver(observer)
					self?.onboardingCloseObserver = nil
				}
				self?.onboardingWindowController = nil
			}
		}

		let controller = NSWindowController(window: window)
		onboardingWindowController = controller
		controller.showWindow(nil)
		window.makeKeyAndOrderFront(nil)
	}

	@objc private func toggleLauncherFromMenu(_ sender: Any?) {
		panelController.toggle()
	}

	@objc private func openSettingsFromMenu(_ sender: Any?) {
		openSettings(.general)
	}

	private func openSettings(_ tab: SettingsTab) {
		settingsSelection.tab = tab
		panelController.hide(restorePreviousApp: false)
		NSApp.activate(ignoringOtherApps: true)

		if let existing = settingsWindowController {
			existing.showWindow(nil)
			existing.window?.makeKeyAndOrderFront(nil)
			return
		}

		let view = makeSettingsView()
		let hosting = NSHostingController(rootView: view)
		let window = NSWindow(contentViewController: hosting)
		window.title = "Riff-Raff Settings"
		window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
		window.setContentSize(NSSize(width: 620, height: 460))
		window.center()

		let controller = NSWindowController(window: window)
		settingsWindowController = controller
		controller.showWindow(nil)
		window.makeKeyAndOrderFront(nil)
	}

	func makeSettingsView() -> SettingsView {
		SettingsView(
			configStore: configStore,
			selection: settingsSelection,
			onSearchConfigChanged: { [weak self] in self?.refreshServices() },
			onReload: { [weak self] in self?.applyConfigFile() ?? "Configuration is unavailable." },
			onScaleChanged: { [weak self] in
				self?.panelController.refreshSize()
			}
		)
	}

	@objc private func openHelpFromMenu(_ sender: Any?) {
		panelController.hide(restorePreviousApp: false)
		NSApp.activate(ignoringOtherApps: true)

		if let existing = helpWindowController {
			existing.showWindow(nil)
			existing.window?.makeKeyAndOrderFront(nil)
			return
		}

		let hosting = NSHostingController(rootView: HelpView(configStore: configStore))
		let window = NSWindow(contentViewController: hosting)
		window.title = "Riff-Raff Help"
		window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
		window.setContentSize(NSSize(width: 800, height: 580))
		window.center()

		let controller = NSWindowController(window: window)
		helpWindowController = controller
		controller.showWindow(nil)
		window.makeKeyAndOrderFront(nil)
	}

	@objc private func revealConfigFile(_ sender: Any?) {
		alternativeApps.revealInFinder(configStore.configFileURL)
	}

	@objc private func reloadConfigFile(_ sender: Any?) {
		feedback.show(applyConfigFile())
		if !panelController.isVisible { panelController.show() }
	}

	private func applyConfigFile() -> String {
		let loaded: RiffRaffConfig
		do {
			loaded = try configStore.read()
		} catch {
			NSLog("RiffRaff: failed to read or decode configuration")
			return "Couldn’t reload config.json. The active configuration is still in use."
		}

		var applied = loaded
		let hotKeyFailed = loaded.hotKey != configStore.config.hotKey && !hotKeyManager.register(loaded.hotKey)
		if hotKeyFailed { applied.hotKey = configStore.config.hotKey }
		configStore.config = applied
		refreshServices()
		panelController.refreshSize()
		return hotKeyFailed
			? "Configuration reloaded. The new shortcut was unavailable, so \(applied.hotKey.displayString) is still active."
			: "Configuration reloaded."
	}

	private func refreshServices() {
		configStore.refreshInstalledBrowsers()
		configStore.refreshInstalledTerminals()
		refreshSearchIndexes()
		clipboardHistory.configure(
			enabled: configStore.config.clipboardHistoryEnabled,
			limit: configStore.config.clipboardHistoryLimit
		)
		faviconService.onIconUpdated = { [weak self] in
			guard let self, !self.queryRouter.query.isEmpty else { return }
			self.queryRouter.refresh()
		}
		faviconService.sync(rules: configStore.config.keywords)
		queryRouter.refreshShellIndex()
		queryRouter.refresh()
	}

	private func reindexApplications() {
		let progress = "Refreshing application and Steam indexes…"
		feedback.show(progress)
		refreshSearchIndexes { [weak self] in
			guard let self, self.feedback.message == progress else { return }
			self.feedback.show("Application and Steam indexes refreshed.")
		}
	}

	private func refreshSearchIndexes(onComplete: (() -> Void)? = nil) {
		var pending = 3
		let finished = { [weak self] in
			pending -= 1
			self?.queryRouter.refresh()
			if pending == 0 { onComplete?() }
		}
		spotlightService.refreshApplicationMetadata(onRefresh: finished)
		spotlightService.scanApplicationDirectoriesAsync(configStore.config.applicationDirectories, onRefresh: finished)
		spotlightService.scanSteamGamesAsync(enabled: configStore.config.includeSteamGames, onRefresh: finished)
	}

	private func performConversion(_ request: ConversionRequest) {
		let query = queryRouter.query
		let clipboardText = request.source == .clipboard ? NSPasteboard.general.string(forType: .string) : nil
		operations.run("Converting…", work: {
			try await Task.detached(priority: .userInitiated) {
				try ConversionTools.run(request, clipboardText: clipboardText)
			}.value
		}) { [weak self] output, owner in
			guard let self, self.queryRouter.query == query else { return }
			guard self.copyConversion(output) else { return }
			if request.operation == .uuid, case .text(let uuid) = output {
				self.queryRouter.query = uuid
			} else if case .text(let text) = output {
				let prefix = text.prefix(20_000)
				let preview = prefix.endIndex == text.endIndex ? text : prefix + "\n…"
				self.operations.preview(title: request.operation.title, body: String(preview), owner: owner) {
					[weak self] in _ = self?.copyConversion(output)
				}
			}
		}
	}

	private func performNetworkRequest(_ request: NetworkRequest) {
		operations.run("Running network diagnostic…", work: { try await NetworkDiagnostics.run(request) }) { [weak self] result, owner in
			guard let self else { return }
			switch result {
			case .preview(let title, let body, let headers):
				self.operations.preview(title: title, body: body, headers: headers, owner: owner)
			case .ports(let bindings, let warning):
				self.queryRouter.displayPortBindings(bindings)
				if let warning { self.feedback.show(warning) }
			}
		}
	}

	func applicationWillTerminate(_ notification: Notification) {
		operations.cancel()
		systemTools.cancelDisplayPreview()
	}

	@discardableResult
	private func copyConversion(_ output: ConversionTools.Output) -> Bool {
		let item = NSPasteboardItem()
		// Clipboard history skips transient results, including JSON and decoded text.
		item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
		let successMessage: String
		switch output {
		case .text(let text):
			item.setString(text, forType: .string)
			successMessage = "Copied to the clipboard."
		case .bytes(let data):
			item.setData(data, forType: NSPasteboard.PasteboardType(UTType.data.identifier))
			successMessage = "Copied \(data.count.formatted()) bytes to the clipboard."
		}
		NSPasteboard.general.clearContents()
		let copied = NSPasteboard.general.writeObjects([item])
		feedback.show(copied ? successMessage : "Riff-Raff couldn’t copy the result.")
		return copied
	}

	private func setupStatusItem() {
		let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
		if let button = item.button {
			button.image = NSImage(
				systemSymbolName: "bolt.horizontal.circle",
				accessibilityDescription: "Riff-Raff"
			)
		}

		let menu = NSMenu()
		menu.addItem(NSMenuItem(title: "Show Riff-Raff", action: #selector(toggleLauncherFromMenu(_:)), keyEquivalent: ""))
		menu.addItem(.separator())

		let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettingsFromMenu(_:)), keyEquivalent: ",")
		menu.addItem(settingsItem)
		menu.addItem(NSMenuItem(title: "Riff-Raff Help", action: #selector(openHelpFromMenu(_:)), keyEquivalent: "?"))
		menu.addItem(NSMenuItem(title: "Reveal Config File", action: #selector(revealConfigFile(_:)), keyEquivalent: ""))
		menu.addItem(NSMenuItem(title: "Reload Config", action: #selector(reloadConfigFile(_:)), keyEquivalent: "r"))
		menu.addItem(.separator())
		menu.addItem(NSMenuItem(title: "Quit Riff-Raff", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

		for menuItem in menu.items where menuItem.action != #selector(NSApplication.terminate(_:)) {
			menuItem.target = self
		}

		item.menu = menu
		statusItem = item
	}
}
