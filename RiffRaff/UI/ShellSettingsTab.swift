import AppKit
import SwiftUI

/// Settings tab for configuring the shell working directory and command `PATH`.
struct ShellSettingsTab: View {
	@Bindable var configStore: ConfigStore

	@State private var selectedPathDir: String?
	@State private var newPathEntry: String = ""

	var body: some View {
		Form {
			Section("Working Directory for Shell Commands") {
				HStack(spacing: 8) {
					TextField(
						"Working Directory (~ for $HOME)",
						text: Binding(
							get: { configStore.config.shellWorkingDirectory },
							set: { newValue in
								configStore.config.shellWorkingDirectory = newValue
								configStore.save()
							}
						)
					)
					.font(.body.monospaced())

					Button("Choose…") {
						chooseWorkingDirectory()
					}

					Button("Reset ($HOME)") {
						configStore.config.shellWorkingDirectory = "~"
						configStore.save()
					}
				}

				Text("Resolved path: \(configStore.config.resolvedShellWorkingDirectory().path)")
					.font(.caption.monospaced())
					.foregroundStyle(.secondary)
					.textSelection(.enabled)
			}

			Section("Command PATH") {
				Picker(
					"PATH Source",
					selection: Binding(
						get: { configStore.config.useCustomCommandPath },
						set: { newValue in
							configStore.config.useCustomCommandPath = newValue
							configStore.save()
						}
					)
				) {
					Text("Default (System $PATH)").tag(false)
					Text("Custom Directories").tag(true)
				}
				.pickerStyle(.segmented)

				Picker("PATH Completion", selection: $configStore.config.pathCompletionMode) {
					ForEach(PathCompletionMode.allCases) { mode in
						Text(mode.title).tag(mode)
					}
				}
				.onChange(of: configStore.config.pathCompletionMode) { _, _ in configStore.save() }

				if configStore.config.useCustomCommandPath {
					List(selection: $selectedPathDir) {
						ForEach(configStore.config.customCommandPathDirectories, id: \.self) { dir in
							Text(dir)
								.font(.body.monospaced())
								.tag(dir)
						}
					}
					.frame(minHeight: 110, maxHeight: 160)

					HStack(spacing: 8) {
						TextField("Add directory (e.g. /opt/homebrew/bin)", text: $newPathEntry)
							.font(.body.monospaced())
						Button("Add") {
							addPathEntry(newPathEntry)
							newPathEntry = ""
						}
						.disabled(newPathEntry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
					}

					HStack {
						Button("Add Folder…") {
							choosePathDirectory()
						}
						Button("Remove Selected") {
							guard let selectedPathDir else { return }
							configStore.config.customCommandPathDirectories.removeAll { $0 == selectedPathDir }
							self.selectedPathDir = nil
							configStore.save()
						}
						.disabled(selectedPathDir == nil)
						Button("Move Up") {
							moveSelectedPath(by: -1)
						}
						.disabled(!canMoveSelectedPath(by: -1))
						Button("Move Down") {
							moveSelectedPath(by: 1)
						}
						.disabled(!canMoveSelectedPath(by: 1))
						Spacer()
						Button("Reset Suggestions") {
							configStore.config.customCommandPathDirectories = RiffRaffConfig.defaultCustomPathDirectories
							selectedPathDir = nil
							configStore.save()
						}
					}
				} else {
					let systemDirs = configStore.config.resolvedCommandPathDirectories()
					VStack(alignment: .leading, spacing: 4) {
						Text("Using inherited system $PATH (\(systemDirs.count) directories):")
							.font(.caption)
							.foregroundStyle(.secondary)
						Text(systemDirs.joined(separator: ":"))
							.font(.caption.monospaced())
							.foregroundStyle(.secondary)
							.textSelection(.enabled)
							.lineLimit(4)
					}
					.padding(.vertical, 4)
				}
			}
		}
		.formStyle(.grouped)
	}

	private func chooseWorkingDirectory() {
		let panel = NSOpenPanel()
		panel.canChooseDirectories = true
		panel.canChooseFiles = false
		panel.allowsMultipleSelection = false
		panel.directoryURL = configStore.config.resolvedShellWorkingDirectory()
		if panel.runModal() == .OK, let url = panel.url {
			let home = FileManager.default.homeDirectoryForCurrentUser.path
			let path = url.path == home ? "~" : (url.path.hasPrefix(home + "/") ? "~" + url.path.dropFirst(home.count) : url.path)
			configStore.config.shellWorkingDirectory = path
			configStore.save()
		}
	}

	private func choosePathDirectory() {
		let panel = NSOpenPanel()
		panel.canChooseDirectories = true
		panel.canChooseFiles = false
		panel.allowsMultipleSelection = false
		if panel.runModal() == .OK, let url = panel.url {
			addPathEntry(url.path)
		}
	}

	private func addPathEntry(_ raw: String) {
		let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty, !configStore.config.customCommandPathDirectories.contains(trimmed) else { return }
		configStore.config.customCommandPathDirectories.append(trimmed)
		configStore.save()
	}

	private func canMoveSelectedPath(by offset: Int) -> Bool {
		guard let selectedPathDir,
		      let idx = configStore.config.customCommandPathDirectories.firstIndex(of: selectedPathDir) else {
			return false
		}
		let target = idx + offset
		return configStore.config.customCommandPathDirectories.indices.contains(target)
	}

	private func moveSelectedPath(by offset: Int) {
		guard let selectedPathDir,
		      let idx = configStore.config.customCommandPathDirectories.firstIndex(of: selectedPathDir) else {
			return
		}
		let target = idx + offset
		guard configStore.config.customCommandPathDirectories.indices.contains(target) else { return }
		configStore.config.customCommandPathDirectories.swapAt(idx, target)
		configStore.save()
	}
}
