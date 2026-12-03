import AppKit
import Observation
import ServiceManagement
import SwiftUI

@Observable
final class SettingsSelection {
	var tab: SettingsTab = .general
}

/// Tabbed settings interface for hotkey, search, keywords, commands, workflows, and configuration management.
struct SettingsView: View {
	@Bindable var configStore: ConfigStore
	@Bindable var selection: SettingsSelection
	var onSearchConfigChanged: () -> Void = {}
	var onReload: () -> String
	var onScaleChanged: () -> Void = {}

	private var scale: CGFloat {
		configStore.config.uiScaleFactor
	}

	var body: some View {
		TabView(selection: $selection.tab) {
			GeneralSettingsTab(
				configStore: configStore,
				onSearchConfigChanged: onSearchConfigChanged,
				onReload: onReload,
				onScaleChanged: onScaleChanged
			)
				.tabItem {
					Label("General", systemImage: "gearshape")
				}
				.tag(SettingsTab.general)

			SearchSettingsTab(
				configStore: configStore,
				onSearchConfigChanged: onSearchConfigChanged
			)
				.tabItem {
					Label("Search", systemImage: "magnifyingglass")
				}
				.tag(SettingsTab.search)

			KeywordsSettingsTab(configStore: configStore)
				.tabItem {
					Label("Keywords", systemImage: "bolt")
				}
				.tag(SettingsTab.keywords)

			DirectoryCommandsSettingsTab(configStore: configStore)
				.tabItem {
					Label("Commands", systemImage: "terminal")
				}
				.tag(SettingsTab.commands)

			WorkflowsSettingsTab(configStore: configStore)
				.tabItem {
					Label("Workflows", systemImage: "flowchart")
				}
				.tag(SettingsTab.workflows)

			ShellSettingsTab(configStore: configStore)
				.tabItem {
					Label("Shell", systemImage: "terminal.fill")
				}
				.tag(SettingsTab.shell)
		}
		.font(.system(size: 13 * scale))
		.environment(\.uiScale, scale)
		.padding(16)
		.frame(minWidth: 680, minHeight: 480)
	}
}

private struct GeneralSettingsTab: View {
	@Bindable var configStore: ConfigStore
	let onSearchConfigChanged: () -> Void
	let onReload: () -> String
	@State private var reloadResult: String?
	let onScaleChanged: () -> Void

	@State private var launchAtLogin: Bool = (SMAppService.mainApp.status == .enabled)
	@State private var loginStatusMessage: String?
	@State private var hotKeyStatusMessage: String?

	var body: some View {
		Form {
			Section("Summoning") {
				LabeledContent("Global Hotkey") {
					HotKeyRecorderButton(shortcut: configStore.config.hotKey) { updated in
						hotKeyStatusMessage = configStore.updateHotKey(updated) ? nil : "That shortcut is unavailable."
					}
				}
				if let hotKeyStatusMessage { Text(hotKeyStatusMessage).foregroundStyle(.secondary) }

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

			MacShortcutsSettings(configStore: configStore)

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
						reloadResult = onReload()
					}
					Spacer()
					Button("Reset to Defaults", role: .destructive) {
						configStore.resetToDefaults()
						onSearchConfigChanged()
						onScaleChanged()
					}
				}
				if let reloadResult { Text(reloadResult).foregroundStyle(.secondary) }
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
	@State private var windowObservers: [NSObjectProtocol] = []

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
		stopRecording()
		isRecording = true
		let targetWindow = NSApp.keyWindow
		if let targetWindow {
			let center = NotificationCenter.default
			windowObservers = [
				center.addObserver(forName: NSWindow.willCloseNotification, object: targetWindow, queue: .main) { _ in
					stopRecording()
				},
				center.addObserver(forName: NSWindow.didResignKeyNotification, object: targetWindow, queue: .main) { _ in
					stopRecording()
				}
			]
		}
		monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
			guard targetWindow == nil || event.window === targetWindow else {
				stopRecording()
				return event
			}
			let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
			if event.keyCode == 53 && flags.isEmpty { // Escape cancels recording
				stopRecording()
				return nil
			}
			guard let updated = HotKeyShortcut.recording(keyCode: UInt32(event.keyCode), flags: flags) else { return nil }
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
		if !windowObservers.isEmpty {
			for observer in windowObservers {
				NotificationCenter.default.removeObserver(observer)
			}
			windowObservers.removeAll()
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
							Text(rule.displayTitle)
								.foregroundStyle(.secondary)
								.lineLimit(1)
							if configStore.config.defaultSearchEngine?.id == rule.id {
								Text("Default").font(.caption).foregroundStyle(.secondary)
							}
						}
						.tag(rule.id)
					}
					.onMove { source, destination in
						configStore.config.keywords.move(fromOffsets: source, toOffset: destination)
						configStore.save()
					}
				}
				Text("Drag to reorder search engines.")
					.font(.caption)
					.foregroundStyle(.secondary)
					.padding(.horizontal, 6)

				HStack {
					Button {
						let newRule = KeywordRule(
							keyword: "new",
							title: "",
							actionKind: .urlTemplate,
							template: "",
							searchQuery: nil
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
			TextField("Keyword", text: Binding(
				get: { rule.keyword },
				set: { rule.keyword = rule.isSearchEngine ? String($0.filter(\.isLetter)) : $0 }
			))
				.font(.body.monospaced())
			TextField("Title", text: $rule.title)

			Picker("Action Kind", selection: $rule.actionKind) {
				ForEach(KeywordActionKind.allCases) { kind in
					Text(kind.displayName).tag(kind)
				}
			}

			if rule.actionKind == .urlTemplate {
				if let fields = rule.searchFields {
					searchFields(url: fields.url, query: fields.query)
				} else if !rule.isSearchEngine {
					searchFields(url: rule.template, query: "")
				} else {
					TextField("URL Template", text: $rule.template)
						.font(.body.monospaced())
				}
				if rule.isSearchEngine {
					Toggle("Show in Sidebar", isOn: Binding(
						get: { rule.showInSidebar != false },
						set: { rule.showInSidebar = $0 }
					))
					if rule.searchURL(for: "example") == nil {
						Text("Enter a keyword using letters, an HTTP(S) URL and a query containing {query} or {raw}.")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
				}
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
			} else {
				TextField("Template ({query} encoded, {raw} literal)", text: $rule.template)
					.font(.body.monospaced())
			}

			TokenListField(
				title: "Extra Arguments (space-separated)",
				values: $rule.arguments,
				separator: .whitespace
			)
			.font(.body.monospaced())

			if rule.actionKind == .shellCommand {
				Toggle("Run in Terminal.app", isOn: $rule.runInTerminal)
			}
		}
		.formStyle(.grouped)
	}

	private func searchFields(url: String, query: String) -> some View {
		Group {
			TextField("URL", text: Binding(
				get: { url },
				set: {
					if let splitIndex = $0.firstIndex(of: "?") {
						rule.template = String($0[..<splitIndex])
						let tail = String($0[$0.index(after: splitIndex)...])
						rule.searchQuery = tail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : tail
					} else {
						rule.template = $0
						if !query.isEmpty { rule.searchQuery = query }
					}
				}
			))
			TextField("Query after ?", text: Binding(
				get: { query },
				set: {
					rule.template = url
					rule.searchQuery = $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0
				}
			), prompt: Text("q={query}"))
		}
		.font(.body.monospaced())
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
			TokenListField(
				title: "Marker Files (comma-separated, *.ext supported, blank = all dirs)",
				values: $rule.markerFiles,
				separator: .comma
			)
			.font(.body.monospaced())
			DirectoryTraitField(title: "Directory Names (comma-separated)", values: $rule.directoryNames)
			DirectoryTraitField(title: "Child File Extensions (comma-separated)", values: $rule.childFileExtensions)
			Toggle("Require all marker files", isOn: $rule.requireAllMarkers)
			TextField("Shell Command", text: $rule.command)
				.font(.body.monospaced())
			Toggle("Open in Terminal.app instead of output drawer", isOn: $rule.runInTerminal)
		}
		.formStyle(.grouped)
	}
}

struct TokenListField: View {
	enum Separator {
		case comma
		case whitespace

		var joiner: String {
			switch self {
			case .comma: return ", "
			case .whitespace: return " "
			}
		}

		func parse(_ value: String) -> [String] {
			switch self {
			case .comma:
				return value.split(separator: ",")
					.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
					.filter { !$0.isEmpty }
			case .whitespace:
				return value.split(whereSeparator: { $0.isWhitespace }).map(String.init)
			}
		}
	}

	let title: String
	@Binding var values: [String]
	let separator: Separator
	@State private var input = ""

	var body: some View {
		TextField(title, text: $input)
			.onAppear { input = values.joined(separator: separator.joiner) }
			.onChange(of: input) { _, value in
				values = separator.parse(value)
			}
			.onChange(of: values) { _, value in
				if separator.parse(input) != value {
					input = value.joined(separator: separator.joiner)
				}
			}
	}
}

private struct DirectoryTraitField: View {
	let title: String
	@Binding var values: [String]?

	var body: some View {
		TokenListField(
			title: title,
			values: Binding(
				get: { values ?? [] },
				set: { values = $0.isEmpty ? nil : $0 }
			),
			separator: .comma
		)
	}
}
