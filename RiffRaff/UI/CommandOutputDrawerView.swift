import AppKit
import SwiftUI

/// Collapsible live command output drawer displayed beneath the launcher results.
struct CommandOutputDrawerView: View {
	@Bindable var commandRunner: CommandRunnerService

	@Environment(\.uiScale) private var uiScale

	var body: some View {
		VStack(spacing: 0) {
			HStack(spacing: 8 * uiScale) {
				if commandRunner.isRunning {
					ProgressView()
						.controlSize(.small)
				} else if let code = commandRunner.exitCode {
					Circle()
						.fill(code == 0 ? Color.green : Color.red)
						.frame(width: 8 * uiScale, height: 8 * uiScale)
				}

				Text(commandRunner.canRerun ? "$ \(commandRunner.activeCommand)" : commandRunner.activeCommand)
					.font(.system(size: 11.5 * uiScale, weight: .semibold, design: .monospaced))
					.lineLimit(1)

				if let dir = commandRunner.workingDirectory {
					Text("in \(dir.lastPathComponent)")
						.font(.system(size: 11 * uiScale))
						.foregroundStyle(.secondary)
						.lineLimit(1)
				}

				Spacer()

				if commandRunner.previewHeaders != nil {
					Picker("Response", selection: $commandRunner.previewTab) {
						ForEach(CommandRunnerService.PreviewTab.allCases, id: \.self) { tab in
							Text(tab.rawValue).tag(tab)
						}
					}
					.pickerStyle(.segmented)
					.labelsHidden()
					.fixedSize()
					.controlSize(.mini)
				}

				if let code = commandRunner.exitCode, !commandRunner.isRunning {
					let elapsed = commandRunner.duration.map { String(format: " (%.2fs)", $0) } ?? ""
					Text("Exit \(code)\(elapsed)")
						.font(.system(size: 10.5 * uiScale, design: .monospaced))
						.foregroundStyle(code == 0 ? .green : .red)
				}

				if commandRunner.isRunning {
					Button("Stop") { commandRunner.cancel() }
						.buttonStyle(.bordered)
						.controlSize(.mini)
				} else if commandRunner.canRerun {
					Button("Rerun") { commandRunner.rerun() }
						.buttonStyle(.bordered)
						.controlSize(.mini)
				}

				Button("Copy") { commandRunner.copyOutput() }
				.buttonStyle(.bordered)
				.controlSize(.mini)

				Button {
					commandRunner.closeDrawer()
				} label: {
					Image(systemName: "xmark")
				}
				.buttonStyle(.plain)
				.foregroundStyle(.secondary)
			}
			.padding(.horizontal, 12 * uiScale)
			.padding(.vertical, 6 * uiScale)
			.background(Color.primary.opacity(0.04))

			ScrollViewReader { proxy in
				ScrollView {
					Text(commandRunner.visibleOutput.isEmpty && commandRunner.isRunning ? "Running…" : commandRunner.visibleOutput)
						.font(.system(size: 11 * uiScale, design: .monospaced))
						.frame(maxWidth: .infinity, alignment: .leading)
						.textSelection(.enabled)
						.padding(10 * uiScale)
						.id("output-bottom")
				}
				.onChange(of: commandRunner.visibleOutput) { _, _ in
					proxy.scrollTo("output-bottom", anchor: commandRunner.canRerun || commandRunner.isRunning ? .bottom : .top)
				}
			}
		}
	}
}
