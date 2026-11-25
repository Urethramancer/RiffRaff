import AppKit
import SwiftUI

/// Application delegate owning core launcher services, status bar menu, hotkey, and windows.
final class AppDelegate: NSObject, NSApplicationDelegate {
	let configStore = ConfigStore()
	let usageTracker = UsageTracker()
	let alternativeApps = AlternativeAppsService()
	let commandRunner = CommandRunnerService()
	let directorySummary = DirectorySummaryService()

	private(set) lazy var spotlightService = SpotlightSearchService(
		applicationDirectories: configStore.config.applicationDirectories
	)
	private(set) lazy var pathBrowser = PathBrowserService(usageTracker: usageTracker)
	private(set) lazy var queryRouter = QueryRouter(
		configStore: configStore,
		usageTracker: usageTracker,
		spotlightService: spotlightService,
		pathBrowser: pathBrowser
	)
	private(set) lazy var sidebarBuilder = MicroSidebarBuilder(
		configStore: configStore,
		alternativeApps: alternativeApps,
		commandRunner: commandRunner,
		usageTracker: usageTracker,
		onOpenSettings: { [weak self] in
			self?.openSettingsFromMenu(nil)
		},
		onReloadConfig: { [weak self] in
			self?.reloadConfigFile(nil)
		}
	)

	let hotKeyManager = HotKeyManager()
	private var panelController: LauncherPanelController!
	private var statusItem: NSStatusItem?
	private var settingsWindowController: NSWindowController?

	func applicationDidFinishLaunching(_ notification: Notification) {
		NSApp.setActivationPolicy(.accessory)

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

		let view = SettingsView(configStore: configStore, hotKeyManager: hotKeyManager)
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

	@objc private func revealConfigFile(_ sender: Any?) {
		alternativeApps.revealInFinder(configStore.configFileURL)
	}

	@objc private func reloadConfigFile(_ sender: Any?) {
		configStore.load()
		hotKeyManager.register(configStore.config.hotKey)
		spotlightService.scanApplicationDirectoriesAsync(configStore.config.applicationDirectories)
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
