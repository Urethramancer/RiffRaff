import SwiftUI

@main
struct RiffRaffApp: App {
	@NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

	var body: some Scene {
		Settings {
			SettingsView(
				configStore: appDelegate.configStore,
				hotKeyManager: appDelegate.hotKeyManager
			)
		}
	}
}
