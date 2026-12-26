import AppKit
import SwiftUI

/// Settings tab for application directories, Steam games, clipboard history, and excluded paths.
struct SearchSettingsTab: View {
	@Bindable var configStore: ConfigStore
	let onSearchConfigChanged: () -> Void

	@State private var selectedAppDir: String?
	@State private var selectedExclusion: String?
	@State private var newExclusionPattern: String = ""

	var body: some View {
		Form {
			Section("Application Directories") {
				List(selection: $selectedAppDir) {
					ForEach(configStore.config.applicationDirectories, id: \.self) { dir in
						Text(dir)
							.font(.body.monospaced())
							.tag(dir)
					}
				}
				.frame(minHeight: 90, maxHeight: 130)

				HStack {
					Button("Add Folder…") {
						addApplicationDirectory()
					}
					Button("Remove Selected") {
						guard let selectedAppDir else { return }
						configStore.config.applicationDirectories.removeAll { $0 == selectedAppDir }
						self.selectedAppDir = nil
						configStore.save()
						onSearchConfigChanged()
					}
					.disabled(selectedAppDir == nil)
				}

				Toggle(
					"Discover Installed Steam Games",
					isOn: Binding(
						get: { configStore.config.includeSteamGames },
						set: { newValue in
							configStore.config.includeSteamGames = newValue
							configStore.save()
							onSearchConfigChanged()
						}
					)
				)
			}

			Section("Clipboard History") {
				Toggle(
					"Enable Persistent Clipboard History",
					isOn: Binding(
						get: { configStore.config.clipboardHistoryEnabled },
						set: { newValue in
							configStore.config.clipboardHistoryEnabled = newValue
							configStore.save()
							onSearchConfigChanged()
						}
					)
				)

				TextField(
					"Clipboard Keyword",
					text: Binding(
						get: { configStore.config.clipboardKeyword },
						set: { newValue in
							configStore.config.clipboardKeyword = newValue
							configStore.save()
						}
					)
				)
				.font(.body.monospaced())

				Stepper(
					"History Limit: \(configStore.config.clipboardHistoryLimit) entries",
					value: Binding(
						get: { configStore.config.clipboardHistoryLimit },
						set: { newValue in
							configStore.config.clipboardHistoryLimit = newValue
							configStore.save()
							onSearchConfigChanged()
						}
					),
					in: 10...200,
					step: 10
				)
			}

			Section("Excluded Paths (Press ⌘. in Launcher to Reveal)") {
				List(selection: $selectedExclusion) {
					ForEach(configStore.config.excludedPathPatterns, id: \.self) { pattern in
						Text(pattern)
							.font(.body.monospaced())
							.tag(pattern)
					}
				}
				.frame(minHeight: 80, maxHeight: 120)

				HStack {
					TextField("Pattern (e.g. **/DerivedData/**)", text: $newExclusionPattern)
						.font(.body.monospaced())
					Button("Add") {
						let trimmed = newExclusionPattern.trimmingCharacters(in: .whitespacesAndNewlines)
						guard !trimmed.isEmpty,
							  !configStore.config.excludedPathPatterns.contains(trimmed) else { return }
						configStore.config.excludedPathPatterns.append(trimmed)
						newExclusionPattern = ""
						configStore.save()
						onSearchConfigChanged()
					}
					.disabled(newExclusionPattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

					Button("Remove") {
						guard let selectedExclusion else { return }
						configStore.config.excludedPathPatterns.removeAll { $0 == selectedExclusion }
						self.selectedExclusion = nil
						configStore.save()
						onSearchConfigChanged()
					}
					.disabled(selectedExclusion == nil)
				}
			}

			Section("Web Search") {
				Toggle("Use Default Search Engine", isOn: Binding(
					get: { configStore.config.webSearchEnabled },
					set: {
						configStore.config.webSearchEnabled = $0
						configStore.save()
					}
				))
				Text("Reorder search engines in Keywords. The top engine is the default.")
					.font(.caption)
					.foregroundStyle(.secondary)
			}

			Section("Command & Input History") {
				Stepper("Overall Limit: \(configStore.config.inputHistoryLimit) entries", value: Binding(
					get: { configStore.config.inputHistoryLimit },
					set: {
						configStore.config.inputHistoryLimit = RiffRaffConfig.clampedInputHistoryLimit($0)
						configStore.save()
					}
				), in: RiffRaffConfig.inputHistoryLimits)

				ForEach(InputHistoryCategory.allCases) { category in
					let rule = configStore.config.inputHistoryRule(for: category)
					HStack {
						Toggle(category.displayName, isOn: Binding(
							get: { configStore.config.inputHistoryRule(for: category).enabled },
							set: { enabled in
								var updated = configStore.config.inputHistoryRule(for: category)
								updated.enabled = enabled
								configStore.config.setInputHistoryRule(updated, for: category)
								configStore.save()
							}
						))
						.disabled(configStore.config.inputHistoryLimit == 0)

						Spacer()

						Stepper(
							"\(rule.limit) entries",
							value: Binding(
								get: { configStore.config.inputHistoryRule(for: category).limit },
								set: { newLimit in
									var updated = configStore.config.inputHistoryRule(for: category)
									updated.limit = newLimit
									configStore.config.setInputHistoryRule(updated, for: category)
									configStore.save()
								}
							),
							in: RiffRaffConfig.inputHistoryLimits
						)
						.fixedSize()
						.disabled(!rule.enabled || configStore.config.inputHistoryLimit == 0)
					}
				}

				HStack {
					Text("Up recalls submitted input (and @-commands dismissed with Esc). Set a limit to 0 or disable a category to stop storing it.")
						.font(.caption)
						.foregroundStyle(.secondary)
					Spacer()
					Button("Clear History", role: .destructive) {
						NotificationCenter.default.post(name: .riffRaffClearInputHistory, object: nil)
					}
				}
			}

			Section("Calculator & Dates") {
				Toggle("Accept Both . and , as Decimal Separators", isOn: Binding(
					get: { configStore.config.calculatorAllowBothDecimalSeparators },
					set: {
						configStore.config.calculatorAllowBothDecimalSeparators = $0
						configStore.save()
					}
				))
				Text("Uses your locale’s decimal separator (\(Locale.autoupdatingCurrent.decimalSeparator ?? ".")) by default. Allowing both can misparse ambiguous numbers.")
					.font(.caption)
					.foregroundStyle(.secondary)

				Picker("Holiday Calendar", selection: Binding(
					get: { configStore.config.holidayTradition },
					set: {
						configStore.config.holidayTradition = $0
						configStore.save()
					}
				)) {
					ForEach(HolidayTradition.allCases) { tradition in
						Text(tradition.displayName).tag(tradition)
					}
				}

				Text(holidayCalendarDescription)
					.font(.caption)
					.foregroundStyle(.secondary)
			}
		}
		.formStyle(.grouped)
	}

	private var holidayCalendarDescription: String {
		let selected = configStore.config.holidayTradition
		if selected == .automatic {
			let detected = selected.resolved(for: .autoupdatingCurrent, timeZone: .autoupdatingCurrent)
			let region = HolidayTradition.inferredRegionCode(locale: .autoupdatingCurrent, timeZone: .autoupdatingCurrent)
			let regionTag = region.map { " (\($0))" } ?? ""
			return "Detected \(detected.displayName)\(regionTag) from your region, currency, and timezone — \(detected.summary). Override on the fly with e.g. scandinavian xmas, english xmas, orthodox easter, or xmas (nordic)."
		}
		return "\(selected.summary). Override on the fly with e.g. scandinavian xmas, english xmas, orthodox easter, or xmas (nordic)."
	}

	private func addApplicationDirectory() {
		let panel = NSOpenPanel()
		panel.canChooseDirectories = true
		panel.canChooseFiles = false
		panel.allowsMultipleSelection = false
		panel.prompt = "Add Directory"

		if panel.runModal() == .OK, let url = panel.url {
			let home = FileManager.default.homeDirectoryForCurrentUser.path
			let displayPath = url.path.hasPrefix(home)
				? "~" + String(url.path.dropFirst(home.count))
				: url.path
			if !configStore.config.applicationDirectories.contains(displayPath) {
				configStore.config.applicationDirectories.append(displayPath)
				configStore.save()
				onSearchConfigChanged()
			}
		}
	}
}
