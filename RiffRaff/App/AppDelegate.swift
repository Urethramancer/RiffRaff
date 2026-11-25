import AppKit
import SwiftUI

/// Application delegate owning core launcher services, status bar menu, hotkey, and windows.
final class AppDelegate: NSObject, NSApplicationDelegate {
	let configStore = ConfigStore()
	let usageTracker = UsageTracker()
	let processTracker = LaunchedProcessTracker()
	let clipboardHistory = ClipboardHistoryService()
	private(set) lazy var alternativeApps = AlternativeAppsService(processTracker: processTracker)
	private(set) lazy var commandRunner = CommandRunnerService(processTracker: processTracker, configStore: configStore)
	private(set) lazy var workflowRunner = WorkflowRunnerService(
		alternativeApps: alternativeApps,
		commandRunner: commandRunner,
		configStore: configStore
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
		onOpenSettings: { [weak self] in
			self?.openSettingsFromMenu(nil)
		},
		onOpenHelp: { [weak self] in
			self?.openHelpFromMenu(nil)
		},
		onReloadConfig: { [weak self] in
			self?.reloadConfigFile(nil)
		}
	)

	let hotKeyManager = HotKeyManager()
	private var panelController: LauncherPanelController!
	private var statusItem: NSStatusItem?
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
			self?.hotKeyManager.register(shortcut)
		}

		let launcherView = LauncherView(
			configStore: configStore,
			queryRouter: queryRouter,
			sidebarBuilder: sidebarBuilder,
			directorySummary: directorySummary,
			commandRunner: commandRunner,
			processTracker: processTracker,
			onSizeChange: { [weak self] hasResults, drawerVisible in
				self?.panelController.updateSize(hasResults: hasResults, drawerVisible: drawerVisible)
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
			onShow: { },
			onHide: { [weak self] in
				self?.queryRouter.clear()
				self?.directorySummary.clear()
			}
		)

		setupStatusItem()
	}

	@objc private func toggleLauncherFromMenu(_ sender: Any?) {
		panelController.toggle()
	}

	@objc private func openSettingsFromMenu(_ sender: Any?) {
		panelController.hide(restorePreviousApp: false)
		NSApp.activate(ignoringOtherApps: true)

		if let existing = settingsWindowController {
			existing.showWindow(nil)
			existing.window?.makeKeyAndOrderFront(nil)
			return
		}

		let view = SettingsView(
			configStore: configStore,
			hotKeyManager: hotKeyManager,
			onSearchConfigChanged: { [weak self] in
				guard let self else { return }
				self.spotlightService.scanApplicationDirectoriesAsync(self.configStore.config.applicationDirectories)
				self.spotlightService.scanSteamGamesAsync(enabled: self.configStore.config.includeSteamGames)
				self.clipboardHistory.configure(
					enabled: self.configStore.config.clipboardHistoryEnabled,
					limit: self.configStore.config.clipboardHistoryLimit
				)
				self.queryRouter.refresh()
			},
			onScaleChanged: { [weak self] in
				self?.panelController.refreshSize()
			}
		)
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
		configStore.load()
		hotKeyManager.register(configStore.config.hotKey)
		spotlightService.scanApplicationDirectoriesAsync(configStore.config.applicationDirectories)
		spotlightService.scanSteamGamesAsync(enabled: configStore.config.includeSteamGames)
		clipboardHistory.configure(
			enabled: configStore.config.clipboardHistoryEnabled,
			limit: configStore.config.clipboardHistoryLimit
		)
		queryRouter.refresh()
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
