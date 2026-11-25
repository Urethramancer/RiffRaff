import AppKit
import Foundation
import Observation

/// Represents an installed web browser selectable for URL keyword actions.
struct BrowserInfo: Identifiable, Hashable {
	let bundleID: String
	let name: String
	let url: URL

	var id: String { bundleID }
}

/// Loads, observes, and persists `RiffRaffConfig` in Application Support.
@Observable
final class ConfigStore {
	var config: RiffRaffConfig
	private(set) var installedBrowsers: [BrowserInfo] = []
	let configFileURL: URL

	var onHotKeyChanged: ((HotKeyShortcut) -> Void)?

	init(configFileURL: URL? = nil) {
		self.configFileURL = configFileURL ?? Self.defaultConfigURL()
		self.config = .defaultConfig
		load()
		refreshInstalledBrowsers()
	}

	static func defaultAppSupportDirectory() -> URL {
		let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
			?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
		return base.appendingPathComponent("RiffRaff", isDirectory: true)
	}

	static func defaultConfigURL() -> URL {
		defaultAppSupportDirectory().appendingPathComponent("config.json")
	}

	func load() {
		let fm = FileManager.default
		guard fm.fileExists(atPath: configFileURL.path) else {
			config = .defaultConfig
			save()
			return
		}

		do {
			let data = try Data(contentsOf: configFileURL)
			let decoder = JSONDecoder()
			config = try decoder.decode(RiffRaffConfig.self, from: data)
		} catch {
			NSLog("RiffRaff: failed to decode config at %@: %@", configFileURL.path, error.localizedDescription)
			config = .defaultConfig
		}
	}

	func save() {
		do {
			let dir = configFileURL.deletingLastPathComponent()
			try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
			let encoder = JSONEncoder()
			encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
			let data = try encoder.encode(config)
			try data.write(to: configFileURL, options: .atomic)
		} catch {
			NSLog("RiffRaff: failed to save config: %@", error.localizedDescription)
		}
	}

	func updateHotKey(_ shortcut: HotKeyShortcut) {
		guard config.hotKey != shortcut else { return }
		config.hotKey = shortcut
		save()
		onHotKeyChanged?(shortcut)
	}

	func resetToDefaults() {
		config = .defaultConfig
		save()
		onHotKeyChanged?(config.hotKey)
	}

	func refreshInstalledBrowsers() {
		guard let probeURL = URL(string: "https://example.com") else { return }
		let appURLs = NSWorkspace.shared.urlsForApplications(toOpen: probeURL)
		var seen = Set<String>()
		var browsers: [BrowserInfo] = []

		for appURL in appURLs {
			guard let bundle = Bundle(url: appURL),
				  let bundleID = bundle.bundleIdentifier,
				  !seen.contains(bundleID) else {
				continue
			}
			seen.insert(bundleID)
			let name = FileManager.default.displayName(atPath: appURL.path)
				.replacingOccurrences(of: ".app", with: "")
			browsers.append(BrowserInfo(bundleID: bundleID, name: name, url: appURL))
		}

		installedBrowsers = browsers.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
	}
}
