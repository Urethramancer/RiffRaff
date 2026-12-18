import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

/// Represents an installed web browser selectable for URL keyword actions.
struct BrowserInfo: Identifiable, Hashable {
	let bundleID: String
	let name: String
	let url: URL

	var id: String { bundleID }
}

/// Represents an installed terminal application selectable for terminal commands.
struct TerminalInfo: Identifiable, Hashable {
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
	private(set) var installedTerminals: [TerminalInfo] = []
	let configFileURL: URL
	let isFirstRun: Bool

	var onHotKeyChanged: ((HotKeyShortcut) -> Bool)?

	init(configFileURL: URL? = nil) {
		self.configFileURL = configFileURL ?? Self.defaultConfigURL()
		self.config = .defaultConfig
		let existed = FileManager.default.fileExists(atPath: self.configFileURL.path)
		self.isFirstRun = !existed
		if existed {
			do {
				config = try read()
			} catch {
				NSLog("RiffRaff: failed to read or decode configuration")
			}
		} else {
			save()
		}
		refreshInstalledBrowsers()
		refreshInstalledTerminals()
	}

	static func defaultAppSupportDirectory() -> URL {
		let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
			?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
		return base.appendingPathComponent("RiffRaff", isDirectory: true)
	}

	static func defaultConfigURL() -> URL {
		defaultAppSupportDirectory().appendingPathComponent("config.json")
	}

	func read() throws -> RiffRaffConfig {
		let data = try Data(contentsOf: configFileURL)
		return try JSONDecoder().decode(RiffRaffConfig.self, from: data)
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

	@discardableResult
	func updateHotKey(_ shortcut: HotKeyShortcut) -> Bool {
		guard config.hotKey != shortcut else { return true }
		guard onHotKeyChanged?(shortcut) != false else { return false }
		config.hotKey = shortcut
		save()
		return true
	}

	func resetToDefaults() {
		let previousShortcut = config.hotKey
		config = .defaultConfig
		if config.hotKey != previousShortcut, onHotKeyChanged?(config.hotKey) == false {
			config.hotKey = previousShortcut
		}
		save()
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

	nonisolated static let defaultTerminalBundleID = "com.apple.Terminal"

	private static let knownTerminalBundleIDs: [String] = [
		"com.apple.Terminal",
		"com.googlecode.iterm2",
		"com.mitchellh.ghostty",
		"dev.warp.Warp-Stable",
		"net.kovidgoyal.kitty",
		"org.alacritty",
		"com.github.wez.wezterm",
		"co.zeit.hyper",
		"org.tabby",
		"com.raphaelamorim.rio",
		"dev.commandline.waveterm"
	]

	func refreshInstalledTerminals() {
		var candidateURLs: [URL] = []
		for bundleID in Self.knownTerminalBundleIDs {
			if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
				candidateURLs.append(url)
			}
		}
		if let commandType = UTType("com.apple.terminal.shell-script") {
			candidateURLs.append(contentsOf: NSWorkspace.shared.urlsForApplications(toOpen: commandType))
		}
		if let configured = config.terminalBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
		   !configured.isEmpty,
		   let customURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: configured) {
			candidateURLs.append(customURL)
		}

		var seen = Set<String>()
		var terminals: [TerminalInfo] = []
		for appURL in candidateURLs {
			guard let bundle = Bundle(url: appURL),
				  let bundleID = bundle.bundleIdentifier,
				  !seen.contains(bundleID) else {
				continue
			}
			seen.insert(bundleID)
			let name = FileManager.default.displayName(atPath: appURL.path)
				.replacingOccurrences(of: ".app", with: "")
			terminals.append(TerminalInfo(bundleID: bundleID, name: name, url: appURL))
		}

		installedTerminals = terminals.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
	}
}
