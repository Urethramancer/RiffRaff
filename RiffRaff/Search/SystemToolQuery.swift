import AppKit
import Foundation

nonisolated enum SystemList: String, Sendable {
	case disk, eject, displays, audio
}

nonisolated enum SystemSnapshot: Sendable {
	case volumes([MountedVolume])
	case displays([DisplaySnapshot])
	case audio([AudioDevice])
}

nonisolated enum SystemAction: Equatable, Sendable {
	case scan(SystemList)
	case eject(MountedVolume)
	case previewDisplay(DisplayIdentity, DisplayResolution)
	case displaysSettings
	case setAudio(AudioDevice)
	case memory
	case battery
	case shortcut(key: String, name: String)
}

enum SystemToolQuery {
	static let commands: [(name: String, title: String, hint: String, symbol: String)] = [
		("disk", "Mounted Volumes", "Show mount paths, capacity and free space", "internaldrive"),
		("eject", "Eject a Volume", "Review removable and ejectable volumes", "eject"),
		("displays", "Displays", "Inspect and preview display modes", "display"),
		("audio", "Audio Devices", "Inspect and select the default input or output", "speaker.wave.2"),
		("memory", "Memory", "Show physical memory, pressure and the largest processes", "memorychip"),
		("battery", "Battery and Power", "Show charge state and battery health", "battery.75percent"),
		("lock", "Lock Mac", "Run the mapped macOS Shortcut", "lock"),
		("desktop", "Show Desktop", "Run the mapped macOS Shortcut", "macwindow"),
		("hidden", "Toggle Hidden Files", "Run the mapped Shortcut with Finder frontmost", "eye.slash"),
		("dark", "Dark Appearance", "Run the mapped macOS Shortcut", "moon"),
		("light", "Light Appearance", "Run the mapped macOS Shortcut", "sun.max"),
		("focus", "Focus", "Run a mapped Focus Shortcut", "moon.circle"),
	]

	static func items(command: String, argument: String, snapshot: SystemSnapshot?, mappings: [String: String]) -> [LauncherItem]? {
		guard let tool = commands.first(where: { $0.name == command }) else { return nil }
		let icon = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil) ?? NSImage()
		func row(_ id: String, _ title: String, _ subtitle: String, _ action: SystemAction? = nil, details: String? = nil) -> LauncherItem {
			LauncherItem(id: "system:\(id)", kind: .utility(action.map(UtilityAction.system) ?? .informational),
				title: title, subtitle: subtitle, url: nil, uti: nil, score: 0, icon: icon, details: details)
		}
		if let list = SystemList(rawValue: command) {
			let scan = row("scan:\(command)", snapshot == nil ? tool.title : "Refresh " + tool.title,
				"↩ \(tool.hint)", .scan(list))
			guard let snapshot else { return [scan] }
			var rows: [LauncherItem] = []
			switch snapshot {
			case .volumes(let volumes):
				rows = volumes.filter { matches(argument, [$0.name, $0.url.path]) }.map { volume in
					let ejecting = list == .eject && volume.ejectable
					let subtitle = list == .eject ? (ejecting ? "↩ Confirm ejection  •  \(volume.url.path)" : "Ejection unavailable  •  \(volume.url.path)")
						: "\(volume.sizes)  •  \(volume.url.path)"
					return row("volume:\(volume.identity):\(volume.url.path)", volume.name, subtitle,
						ejecting ? .eject(volume) : nil, details: "\(volume.sizes)\nMounted at \(volume.url.path)")
				}
			case .displays(let displays):
				let mirrored = displays.contains(where: \.mirrored)
				for display in displays {
					let current = display.current?.description ?? "Resolution unavailable"
					let identifier = String(display.identity.id)
					let details = [display.name, "Current mode  \(current)", mirrored ? "Displays are mirrored." : nil]
						.compactMap { $0 }.joined(separator: "\n")
					let availableModes = display.modes.filter { $0 != display.current }
					let acceptsDisplay = matches(argument, [display.name, current, identifier])
					if acceptsDisplay {
						rows.append(row("display:\(identifier):current", display.name, "Current · \(current)",
							mirrored || availableModes.isEmpty ? .displaysSettings : nil, details: details))
					}
					for mode in availableModes where acceptsDisplay || matches(argument, [mode.description]) {
						rows.append(row("display:\(identifier):\(mode.modeID):\(mode.description)", mode.description,
							"\(display.name)  •  " + (mirrored ? "↩ Open Displays Settings" : "↩ Preview mode"),
							mirrored ? .displaysSettings : .previewDisplay(display.identity, mode), details: details))
					}
				}
				rows.append(row("display:settings", "Open Displays Settings", "Manage mirroring and display options", .displaysSettings))
			case .audio(let devices):
				let parts = argument.split(maxSplits: 1, whereSeparator: \.isWhitespace)
				let scope = parts.first.flatMap { AudioDirection(rawValue: $0.lowercased()) }
				let filter = scope == nil ? argument : (parts.count == 2 ? String(parts[1]) : "")
				let direction = scope ?? .output
				rows = devices.filter { $0.direction == direction && matches(filter, [$0.name]) }.map { device in
					row("audio:\(device.direction.rawValue):\(device.uid)", device.name,
						device.isDefault ? "Current default \(device.direction.rawValue)" : "↩ Set default \(device.direction.rawValue)",
						device.isDefault ? nil : .setAudio(device))
				}
			}
			if rows.isEmpty { rows = [row("empty:\(command)", "No matching \(tool.title.lowercased())", "Change the filter or refresh.")] }
			return rows + [scan]
		}
		if command == "memory" || command == "battery" {
			return [row(command, tool.title, argument.isEmpty ? "↩ \(tool.hint)" : "Use @\(command) without arguments.",
				argument.isEmpty ? (command == "memory" ? .memory : .battery) : nil)]
		}
		if command != "focus" && !argument.isEmpty {
			return [row(command, tool.title, "Use @\(command) without arguments.")]
		}
		let key = MacShortcuts.key(command: command, argument: argument)
		let label = "@" + key.replacingOccurrences(of: ":", with: " ")
		func shortcut(_ key: String, title: String) -> LauncherItem? {
			guard let name = MacShortcuts.name(for: key, mappings: mappings) else { return nil }
			return row("shortcut:\(key)", title, "↩ Run \(name)", .shortcut(key: key, name: name))
		}
		var shortcuts = [shortcut(key, title: argument.isEmpty ? tool.title : "Focus · \(argument)")].compactMap { $0 }
		if command == "focus" && argument.isEmpty {
			shortcuts += mappings.keys.sorted().filter { $0.hasPrefix("focus:") }.compactMap {
				shortcut($0, title: "Focus · " + $0.dropFirst("focus:".count))
			}
		}
		if !shortcuts.isEmpty { return shortcuts }
		return [LauncherItem(id: "system:shortcut:settings", kind: .utility(.openSettings(.general)),
			title: "Set up \(label)", subtitle: "↩ Open General Settings and map an existing macOS Shortcut",
			url: nil, uti: nil, score: 0, icon: icon)]
	}

	private static func matches(_ filter: String, _ values: [String]) -> Bool {
		filter.isEmpty || values.contains { $0.localizedCaseInsensitiveContains(filter) }
	}
}
