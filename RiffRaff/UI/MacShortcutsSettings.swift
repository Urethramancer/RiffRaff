import SwiftUI

struct MacShortcutsSettings: View {
	let configStore: ConfigStore
	@State private var focusName = ""

	var body: some View {
		Section("macOS Shortcuts") {
			ForEach(MacShortcuts.commands + ["focus:off"], id: \.self) { key in
				field(key)
			}
			ForEach(focusKeys, id: \.self) { key in
				HStack {
					field(key)
					Button(role: .destructive) {
						update(key, nil)
					} label: {
						Image(systemName: "minus.circle")
					}
					.help("Remove this Focus mapping")
				}
			}
			HStack {
				TextField("Focus name", text: $focusName)
				Button("Add Focus") {
					if let newKey {
						update(newKey, "")
						focusName = ""
					}
				}
				.disabled(newKey == nil)
			}
			Text("Enter the exact names of your shortcuts in the Shortcuts app. Leave a field blank to skip it.")
				.font(.caption)
				.foregroundStyle(.secondary)
		}
	}

	private var focusKeys: [String] {
		configStore.config.macOSShortcuts.keys.filter { $0.hasPrefix("focus:") && $0 != "focus:off" }.sorted()
	}

	private var newKey: String? {
		let name = focusName.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !name.isEmpty, name.caseInsensitiveCompare("off") != .orderedSame else { return nil }
		let key = MacShortcuts.key(command: "focus", argument: name)
		return configStore.config.macOSShortcuts[key] == nil ? key : nil
	}

	private func field(_ key: String) -> some View {
		let label = "@" + key.replacingOccurrences(of: ":", with: " ")
		return TextField(label, text: Binding(
			get: { configStore.config.macOSShortcuts[key] ?? "" },
			set: { update(key, $0) }
		))
	}

	private func update(_ key: String, _ value: String?) {
		configStore.config.macOSShortcuts[key] = value
		configStore.save()
	}
}
