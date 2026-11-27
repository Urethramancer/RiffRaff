import AppKit
import SwiftUI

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
	private(set) lazy var queryRouter = QueryRouter(
		configStore: configStore,
		usageTracker: usageTracker,
		spotlightService: spotlightService,
		pathBrowser: pathBrowser,
		clipboardHistory: clipboardHistory,
		processTracker: processTracker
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
		}
	)

	let hotKeyManager = HotKeyManager()
	private var panelController: LauncherPanelController!
	private var statusItem: NSStatusItem?
	private let settingsSelection = SettingsSelection()
	private var settingsWindowController: NSWindowController?
	private var helpWindowController: NSWindowController?

	func applicationDidFinishLaunching(_ notification: Notification) {
		NSApp.setActivationPolicy(.accessory)

		clipboardHistory.configure(
			enabled: configStore.config.clipboardHistoryEnabled,
			limit: configStore.config.clipboardHistoryLimit
		)

		hotKeyManager.onTrigger = { [weak self] in
			self?.panelController.toggle()
		}
		hotKeyManager.register(configStore.config.hotKey)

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
				self?.feedback.show(nil)
				self?.queryRouter.clear()
				self?.directorySummary.clear()
			}
		)

		setupStatusItem()
		queryRouter.refreshShellIndex()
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
		window.setContentSize(NSSize(width: 720, height: 500))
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
		refreshSearchIndexes()
		clipboardHistory.configure(
			enabled: configStore.config.clipboardHistoryEnabled,
			limit: configStore.config.clipboardHistoryLimit
		)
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
