import AppKit
import ServiceManagement
import SwiftUI

/// Tabbed settings interface for hotkey, search, keywords, commands, workflows, and configuration management.
struct SettingsView: View {
	@Bindable var configStore: ConfigStore
	let hotKeyManager: HotKeyManager
	var onSearchConfigChanged: () -> Void = {}
	var onScaleChanged: () -> Void = {}

	private var scale: CGFloat {
		configStore.config.uiScaleFactor
	}

	var body: some View {
		TabView {
			GeneralSettingsTab(
				configStore: configStore,
				hotKeyManager: hotKeyManager,
				onSearchConfigChanged: onSearchConfigChanged,
				onScaleChanged: onScaleChanged
			)
				.tabItem {
					Label("General", systemImage: "gearshape")
				}

			SearchSettingsTab(
				configStore: configStore,
				onSearchConfigChanged: onSearchConfigChanged
			)
				.tabItem {
					Label("Search", systemImage: "magnifyingglass")
				}

			KeywordsSettingsTab(configStore: configStore)
				.tabItem {
					Label("Keywords", systemImage: "bolt")
				}

			DirectoryCommandsSettingsTab(configStore: configStore)
				.tabItem {
					Label("Commands", systemImage: "terminal")
				}

			WorkflowsSettingsTab(configStore: configStore)
				.tabItem {
					Label("Workflows", systemImage: "flowchart")
				}

			ShellSettingsTab(configStore: configStore)
				.tabItem {
					Label("Shell", systemImage: "terminal.fill")
				}
		}
		.font(.system(size: 13 * scale))
		.environment(\.uiScale, scale)
		.padding(16)
		.frame(minWidth: 680, minHeight: 480)
	}
}

private struct GeneralSettingsTab: View {
	@Bindable var configStore: ConfigStore
	let hotKeyManager: HotKeyManager
	let onSearchConfigChanged: () -> Void
	let onScaleChanged: () -> Void

	@State private var launchAtLogin: Bool = (SMAppService.mainApp.status == .enabled)
	@State private var loginStatusMessage: String?

	var body: some View {
		Form {
			Section("Summoning") {
				LabeledContent("Global Hotkey") {
					HotKeyRecorderButton(shortcut: configStore.config.hotKey) { updated in
						configStore.updateHotKey(updated)
						hotKeyManager.register(updated)
					}
				}

				Stepper(
					"Maximum Results: \(configStore.config.maxResults)",
					value: Binding(
						get: { configStore.config.maxResults },
						set: { newValue in
							configStore.config.maxResults = newValue
							configStore.save()
						}
					),
					in: 5...25
				)

				Picker(
					"General App Scale",
					selection: Binding(
						get: { RiffRaffConfig.clampedUIScalePercent(configStore.config.uiScalePercent) },
						set: { newValue in
							configStore.config.uiScalePercent = RiffRaffConfig.clampedUIScalePercent(newValue)
							configStore.save()
							onScaleChanged()
						}
					)
				) {
					ForEach(RiffRaffConfig.supportedUIScalePercents, id: \.self) { percent in
						Text("\(percent)%").tag(percent)
					}
				}

				Picker(
					"Launcher Text Field Scale",
					selection: Binding(
						get: { RiffRaffConfig.clampedUIScalePercent(configStore.config.searchFieldScalePercent) },
						set: { newValue in
							configStore.config.searchFieldScalePercent = RiffRaffConfig.clampedUIScalePercent(newValue)
							configStore.save()
							onScaleChanged()
						}
					)
				) {
					ForEach(RiffRaffConfig.supportedUIScalePercents, id: \.self) { percent in
						Text("\(percent)%").tag(percent)
					}
				}

				Toggle("Launch Riff-Raff at Login", isOn: $launchAtLogin)
					.onChange(of: launchAtLogin) { _, enabled in
						do {
							if enabled {
								try SMAppService.mainApp.register()
							} else {
								try SMAppService.mainApp.unregister()
							}
							loginStatusMessage = nil
						} catch {
							loginStatusMessage = error.localizedDescription
							launchAtLogin = (SMAppService.mainApp.status == .enabled)
						}
					}

				if let loginStatusMessage {
					Text(loginStatusMessage)
						.font(.caption)
						.foregroundStyle(.red)
				}
			}

			Section("Running App Shortcuts") {
				Toggle(
					"Confirm Quit (⌘Q)",
					isOn: Binding(
						get: { configStore.config.confirmAppQuit },
						set: { newValue in
							configStore.config.confirmAppQuit = newValue
							configStore.save()
						}
					)
				)

				Toggle(
					"Confirm sending SIGKILL (⌘K)",
					isOn: Binding(
						get: { configStore.config.confirmAppForceQuit },
						set: { newValue in
							configStore.config.confirmAppForceQuit = newValue
							configStore.save()
						}
					)
				)
			}

			Section("Configuration File") {
				LabeledContent("Path") {
					Text(configStore.configFileURL.path)
						.font(.caption.monospaced())
						.textSelection(.enabled)
						.lineLimit(2)
				}

				HStack {
					Button("Reveal in Finder") {
						NSWorkspace.shared.activateFileViewerSelecting([configStore.configFileURL])
					}
					Button("Reload from Disk") {
						configStore.load()
						hotKeyManager.register(configStore.config.hotKey)
						onSearchConfigChanged()
					}
					Spacer()
					Button("Reset to Defaults", role: .destructive) {
						configStore.resetToDefaults()
					}
				}
			}
		}
		.formStyle(.grouped)
	}
}

private struct HotKeyRecorderButton: View {
	let shortcut: HotKeyShortcut
	let onChange: (HotKeyShortcut) -> Void

	@State private var isRecording: Bool = false
	@State private var monitor: Any?

	var body: some View {
		HStack(spacing: 8) {
			Button(isRecording ? "Press shortcut…" : shortcut.displayString) {
				toggleRecording()
			}
			.buttonStyle(.borderedProminent)
			.tint(isRecording ? .orange : .accentColor)

			if isRecording {
				Button("Cancel") {
					stopRecording()
				}
				.buttonStyle(.bordered)
			}
		}
		.onDisappear {
			stopRecording()
		}
	}

	private func toggleRecording() {
		if isRecording {
			stopRecording()
		} else {
			startRecording()
		}
	}

	private func startRecording() {
		isRecording = true
		monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
			let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
			if event.keyCode == 53 && flags.isEmpty { // Escape cancels recording
				stopRecording()
				return nil
			}
			let carbonMods = HotKeyShortcut.carbonModifiers(from: flags)
			guard carbonMods != 0 else {
				return nil // Require at least one modifier key
			}
			let updated = HotKeyShortcut(keyCode: UInt32(event.keyCode), modifiers: carbonMods)
			stopRecording()
			onChange(updated)
			return nil
		}
	}

	private func stopRecording() {
		isRecording = false
		if let monitor {
			NSEvent.removeMonitor(monitor)
			self.monitor = nil
		}
	}
}

private struct KeywordsSettingsTab: View {
	@Bindable var configStore: ConfigStore
	@State private var selectedID: UUID?

	var body: some View {
		HSplitView {
			VStack(spacing: 0) {
				List(selection: $selectedID) {
					ForEach(configStore.config.keywords) { rule in
						HStack {
							Text(rule.keyword)
								.font(.system(.body, design: .monospaced).bold())
							Text(rule.title)
								.foregroundStyle(.secondary)
								.lineLimit(1)
						}
						.tag(rule.id)
					}
				}

				HStack {
					Button {
						let newRule = KeywordRule(
							keyword: "new",
							title: "New Keyword",
							actionKind: .urlTemplate,
							template: "https://example.com/?q={query}"
						)
						configStore.config.keywords.append(newRule)
						configStore.save()
						selectedID = newRule.id
					} label: {
						Image(systemName: "plus")
					}
					Button {
						guard let selectedID else { return }
						configStore.config.keywords.removeAll { $0.id == selectedID }
						configStore.save()
						self.selectedID = configStore.config.keywords.first?.id
					} label: {
						Image(systemName: "minus")
					}
					.disabled(selectedID == nil)
					Spacer()
				}
				.padding(6)
			}
			.frame(minWidth: 200, maxWidth: 230)

			if let selectedRule = configStore.config.keywords.first(where: { $0.id == selectedID }) {
				KeywordRuleEditor(
					rule: Binding(
						get: {
							configStore.config.keywords.first(where: { $0.id == selectedRule.id }) ?? selectedRule
						},
						set: { newValue in
							guard let index = configStore.config.keywords.firstIndex(where: { $0.id == selectedRule.id }) else {
								return
							}
							configStore.config.keywords[index] = newValue
							configStore.save()
						}
					),
					browsers: configStore.installedBrowsers
				)
				.id(selectedRule.id)
			} else {
				ContentUnavailableView("Select a Keyword", systemImage: "bolt")
			}
		}
		.onAppear {
			if selectedID == nil {
				selectedID = configStore.config.keywords.first?.id
			}
		}
	}
}

private struct KeywordRuleEditor: View {
	@Binding var rule: KeywordRule
	let browsers: [BrowserInfo]

	var body: some View {
		Form {
			TextField("Keyword", text: $rule.keyword)
				.font(.body.monospaced())
			TextField("Title", text: $rule.title)

			Picker("Action Kind", selection: $rule.actionKind) {
				ForEach(KeywordActionKind.allCases) { kind in
					Text(kind.displayName).tag(kind)
				}
			}

			TextField("Template ({query} encoded, {raw} literal)", text: $rule.template)
				.font(.body.monospaced())

			if rule.actionKind == .urlTemplate {
				Picker(
					"Browser",
					selection: Binding(
						get: { rule.browserBundleID ?? "" },
						set: { rule.browserBundleID = $0.isEmpty ? nil : $0 }
					)
				) {
					Text("System Default Browser").tag("")
					ForEach(browsers) { browser in
						Text(browser.name).tag(browser.bundleID)
					}
				}
			}

			TextField(
				"Extra Arguments (space-separated)",
				text: Binding(
					get: { rule.arguments.joined(separator: " ") },
					set: { raw in
						rule.arguments = raw
							.split(whereSeparator: { $0.isWhitespace })
							.map(String.init)
					}
				)
			)
			.font(.body.monospaced())

			if rule.actionKind == .shellCommand {
				Toggle("Run in Terminal.app", isOn: $rule.runInTerminal)
			}
		}
		.formStyle(.grouped)
	}
}

private struct DirectoryCommandsSettingsTab: View {
	@Bindable var configStore: ConfigStore
	@State private var selectedID: UUID?

	var body: some View {
		HSplitView {
			VStack(spacing: 0) {
				List(selection: $selectedID) {
					ForEach(configStore.config.directoryCommands) { rule in
						VStack(alignment: .leading) {
							Text(rule.name)
								.font(.body.weight(.medium))
							Text(rule.command)
								.font(.caption.monospaced())
								.foregroundStyle(.secondary)
								.lineLimit(1)
						}
						.tag(rule.id)
					}
				}

				HStack {
					Button {
						let newRule = DirectoryCommandRule(
							name: "Custom Command",
							markerFiles: [],
							command: "ls -la"
						)
						configStore.config.directoryCommands.append(newRule)
						configStore.save()
						selectedID = newRule.id
					} label: {
						Image(systemName: "plus")
					}
					Button {
						guard let selectedID else { return }
						configStore.config.directoryCommands.removeAll { $0.id == selectedID }
						configStore.save()
						self.selectedID = configStore.config.directoryCommands.first?.id
					} label: {
						Image(systemName: "minus")
					}
					.disabled(selectedID == nil)
					Spacer()
				}
				.padding(6)
			}
			.frame(minWidth: 200, maxWidth: 230)

			if let selectedRule = configStore.config.directoryCommands.first(where: { $0.id == selectedID }) {
				DirectoryCommandEditor(
					rule: Binding(
						get: {
							configStore.config.directoryCommands.first(where: { $0.id == selectedRule.id }) ?? selectedRule
						},
						set: { newValue in
							guard let index = configStore.config.directoryCommands.firstIndex(where: { $0.id == selectedRule.id }) else {
								return
							}
							configStore.config.directoryCommands[index] = newValue
							configStore.save()
						}
					)
				)
				.id(selectedRule.id)
			} else {
				ContentUnavailableView("Select a Command", systemImage: "terminal")
			}
		}
		.onAppear {
			if selectedID == nil {
				selectedID = configStore.config.directoryCommands.first?.id
			}
		}
	}
}

private struct DirectoryCommandEditor: View {
	@Binding var rule: DirectoryCommandRule

	var body: some View {
		Form {
			TextField("Name", text: $rule.name)
			TextField(
				"Marker Files (comma-separated, *.ext supported, blank = all dirs)",
				text: Binding(
					get: { rule.markerFiles.joined(separator: ", ") },
					set: { raw in
						rule.markerFiles = raw
							.split(separator: ",")
							.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
							.filter { !$0.isEmpty }
					}
				)
			)
			.font(.body.monospaced())
			Toggle("Require all marker files", isOn: $rule.requireAllMarkers)
			TextField("Shell Command", text: $rule.command)
				.font(.body.monospaced())
			Toggle("Open in Terminal.app instead of output drawer", isOn: $rule.runInTerminal)
		}
		.formStyle(.grouped)
	}
}
