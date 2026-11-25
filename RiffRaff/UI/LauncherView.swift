import AppKit
import SwiftUI

/// Primary floating Alfred-style launcher window view with micro-sidebar and output drawer.
struct LauncherView: View {
	let configStore: ConfigStore
	@Bindable var queryRouter: QueryRouter
	let sidebarBuilder: MicroSidebarBuilder
	let directorySummary: DirectorySummaryService
	let commandRunner: CommandRunnerService
	let onSizeChange: (Bool, Bool) -> Void
	let onDismiss: (Bool) -> Void

	@State private var selectedResultIndex: Int = 0
	@State private var isSidebarFocused: Bool = false
	@State private var selectedSidebarIndex: Int = 0
	@State private var sidebarActions: [MicroSidebarAction] = []

	private var selectedItem: LauncherItem? {
		guard queryRouter.results.indices.contains(selectedResultIndex) else { return nil }
		return queryRouter.results[selectedResultIndex]
	}

	var body: some View {
		VStack(spacing: 0) {
			searchBar

			if !queryRouter.results.isEmpty {
				Divider()
					.opacity(0.45)

				HStack(spacing: 0) {
					resultsList
						.frame(width: 390)

					Divider()
						.opacity(0.45)

					microSidebar
						.frame(width: 330)
				}
				.frame(maxHeight: .infinity)
			}

			if commandRunner.isDrawerVisible {
				Divider()
					.opacity(0.45)

				CommandOutputDrawerView(commandRunner: commandRunner)
					.frame(height: 180)
			}
		}
		.background(.ultraThickMaterial)
		.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
		.overlay(
			RoundedRectangle(cornerRadius: 14, style: .continuous)
				.strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
		)
		.onChange(of: queryRouter.results) { _, newResults in
			selectedResultIndex = 0
			isSidebarFocused = false
			selectedSidebarIndex = 0
			syncSelectionSideEffects(for: newResults.first)
			onSizeChange(!newResults.isEmpty, commandRunner.isDrawerVisible)
		}
		.onChange(of: selectedResultIndex) { _, _ in
			isSidebarFocused = false
			selectedSidebarIndex = 0
			syncSelectionSideEffects(for: selectedItem)
		}
		.onChange(of: commandRunner.isDrawerVisible) { _, drawerVisible in
			onSizeChange(!queryRouter.results.isEmpty, drawerVisible)
		}
	}

	private var searchBar: some View {
		HStack(spacing: 10) {
			Group {
				if queryRouter.isSearchingSpotlight {
					ProgressView()
						.controlSize(.small)
				} else {
					Image(systemName: queryRouter.mode.badgeTitle == nil ? "magnifyingglass" : "bolt.fill")
						.font(.system(size: 17, weight: .medium))
						.foregroundStyle(.secondary)
				}
			}
			.frame(width: 22, height: 22)

			if let badge = queryRouter.mode.badgeTitle {
				Text(badge)
					.font(.system(size: 12, weight: .semibold, design: .rounded))
					.padding(.horizontal, 8)
					.padding(.vertical, 3)
					.background(Color.accentColor.opacity(0.18))
					.foregroundStyle(Color.accentColor)
					.clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
			}

			SearchField(
				text: $queryRouter.query,
				placeholder: "Launch apps, files, keywords, or type ~/ path…",
				handlers: makeKeyHandlers()
			)
			.frame(height: 30)

			if !queryRouter.results.isEmpty {
				Text(isSidebarFocused ? "Sidebar  ← back" : "Tab / ⌘1–9")
					.font(.system(size: 11, weight: .medium))
					.foregroundStyle(.tertiary)
					.padding(.horizontal, 6)
					.padding(.vertical, 3)
					.background(Color.primary.opacity(0.05))
					.clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
			}
		}
		.padding(.horizontal, 16)
		.frame(height: 62)
	}

	private var resultsList: some View {
		ScrollViewReader { proxy in
			ScrollView {
				LazyVStack(spacing: 2) {
					ForEach(Array(queryRouter.results.enumerated()), id: \.element.id) { index, item in
						LauncherResultRow(
							item: item,
							isSelected: index == selectedResultIndex,
							isDimmed: isSidebarFocused && index == selectedResultIndex
						)
						.id(item.id)
						.contentShape(Rectangle())
						.onTapGesture {
							if selectedResultIndex == index {
								executePrimarySelected()
							} else {
								selectedResultIndex = index
							}
						}
					}
				}
				.padding(8)
			}
			.onChange(of: selectedResultIndex) { _, newIndex in
				if queryRouter.results.indices.contains(newIndex) {
					withAnimation(.easeOut(duration: 0.08)) {
						proxy.scrollTo(queryRouter.results[newIndex].id, anchor: .center)
					}
				}
			}
		}
	}

	private var microSidebar: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 10) {
				if let item = selectedItem {
					HStack(spacing: 8) {
						Image(nsImage: item.icon)
							.resizable()
							.frame(width: 24, height: 24)
						VStack(alignment: .leading, spacing: 1) {
							Text(item.title)
								.font(.system(size: 12, weight: .semibold))
								.lineLimit(1)
							Text(item.subtitle)
								.font(.system(size: 10))
								.foregroundStyle(.secondary)
								.lineLimit(1)
								.truncationMode(.middle)
						}
					}
					.padding(.horizontal, 4)

					if item.kind == .directory, let summary = directorySummary.currentSummary {
						DirectorySummaryCard(summary: summary)
					}

					let grouped = groupedSidebarActions()
					ForEach(grouped, id: \.section) { group in
						VStack(alignment: .leading, spacing: 3) {
							Text(group.section.rawValue.uppercased())
								.font(.system(size: 9.5, weight: .semibold))
								.foregroundStyle(.secondary)
								.padding(.horizontal, 6)
								.padding(.top, 2)

							ForEach(group.items, id: \.action.id) { entry in
								MicroSidebarRow(
									action: entry.action,
									isFocused: isSidebarFocused && entry.flatIndex == selectedSidebarIndex
								)
								.contentShape(Rectangle())
								.onTapGesture {
									entry.action.perform()
								}
							}
						}
					}
				}
			}
			.padding(10)
		}
	}

	private func groupedSidebarActions() -> [(section: SidebarSection, items: [(flatIndex: Int, action: MicroSidebarAction)])] {
		var result: [(section: SidebarSection, items: [(flatIndex: Int, action: MicroSidebarAction)])] = []
		for section in SidebarSection.allCases {
			let items = sidebarActions.enumerated()
				.filter { $0.element.section == section }
				.map { (flatIndex: $0.offset, action: $0.element) }
			if !items.isEmpty {
				result.append((section: section, items: items))
			}
		}
		return result
	}

	private func syncSelectionSideEffects(for item: LauncherItem?) {
		guard let item else {
			sidebarActions = []
			directorySummary.clear()
			return
		}

		sidebarActions = sidebarBuilder.buildActions(for: item) {
			onDismiss(false)
		}

		if item.kind == .directory, let url = item.url {
			directorySummary.summarize(directoryURL: url)
		} else {
			directorySummary.clear()
		}
	}

	private func executePrimarySelected() {
		if isSidebarFocused, sidebarActions.indices.contains(selectedSidebarIndex) {
			sidebarActions[selectedSidebarIndex].perform()
			return
		}
		guard let item = selectedItem else { return }
		sidebarBuilder.executePrimary(item: item) {
			onDismiss(false)
		}
	}

	private func makeKeyHandlers() -> SearchFieldKeyHandlers {
		SearchFieldKeyHandlers(
			onMoveUp: {
				if isSidebarFocused {
					if selectedSidebarIndex > 0 {
						selectedSidebarIndex -= 1
					}
				} else if !queryRouter.results.isEmpty {
					selectedResultIndex = (selectedResultIndex - 1 + queryRouter.results.count) % queryRouter.results.count
				}
			},
			onMoveDown: {
				if isSidebarFocused {
					if selectedSidebarIndex + 1 < sidebarActions.count {
						selectedSidebarIndex += 1
					}
				} else if !queryRouter.results.isEmpty {
					selectedResultIndex = (selectedResultIndex + 1) % queryRouter.results.count
				}
			},
			onMoveLeft: {
				if isSidebarFocused {
					isSidebarFocused = false
					return true
				}
				return false
			},
			onMoveRightAtEnd: {
				if !isSidebarFocused && !sidebarActions.isEmpty {
					isSidebarFocused = true
					selectedSidebarIndex = 0
					return true
				}
				return false
			},
			onTab: {
				if case .path = queryRouter.mode {
					if let completed = PathBrowserService.tabComplete(
						currentInput: queryRouter.query,
						selectedItem: selectedItem
					) {
						queryRouter.query = completed
					}
					return true
				}
				if !sidebarActions.isEmpty {
					isSidebarFocused.toggle()
					selectedSidebarIndex = 0
					return true
				}
				return false
			},
			onSubmit: {
				executePrimarySelected()
			},
			onCancel: {
				if isSidebarFocused {
					isSidebarFocused = false
				} else if commandRunner.isDrawerVisible {
					commandRunner.closeDrawer()
				} else {
					onDismiss(true)
				}
			},
			onCommandDigit: { digit in
				if let action = sidebarActions.first(where: { $0.shortcutNumber == digit }) {
					action.perform()
					return true
				}
				return false
			},
			onCommandUp: {
				if case .path = queryRouter.mode,
				   let parent = PathBrowserService.parentPathInput(for: queryRouter.query) {
					queryRouter.query = parent
					return true
				}
				return false
			},
			onCommandKey: { key in
				guard let item = selectedItem, let url = item.url else { return false }
				switch key {
				case "r":
					if let action = sidebarActions.first(where: { $0.id.hasPrefix("reveal:") }) {
						action.perform()
						return true
					}
				case "c":
					if let action = sidebarActions.first(where: { $0.id.hasPrefix("copy:") || $0.id == "kw-copy-url" }) {
						action.perform()
						return true
					}
				case "t":
					if item.kind == .directory {
						commandRunner.openInTerminal(directoryURL: url)
						onDismiss(false)
						return true
					}
				case "y":
					if item.kind == .file {
						QuickLookController.shared.preview(url: url)
						return true
					}
				default:
					break
				}
				return false
			}
		)
	}
}

private struct LauncherResultRow: View {
	let item: LauncherItem
	let isSelected: Bool
	let isDimmed: Bool

	var body: some View {
		HStack(spacing: 10) {
			Image(nsImage: item.icon)
				.resizable()
				.frame(width: 28, height: 28)

			VStack(alignment: .leading, spacing: 2) {
				Text(item.title)
					.font(.system(size: 13.5, weight: .medium))
					.lineLimit(1)
				Text(item.subtitle)
					.font(.system(size: 11))
					.foregroundStyle(isSelected && !isDimmed ? AnyShapeStyle(.primary.opacity(0.75)) : AnyShapeStyle(.secondary))
					.lineLimit(1)
					.truncationMode(.middle)
			}

			Spacer(minLength: 4)

			if item.kind == .directory {
				Image(systemName: "chevron.right")
					.font(.system(size: 10, weight: .semibold))
					.foregroundStyle(.tertiary)
			}
		}
		.padding(.horizontal, 10)
		.padding(.vertical, 6)
		.background(
			RoundedRectangle(cornerRadius: 8, style: .continuous)
				.fill(
					isSelected
						? Color.accentColor.opacity(isDimmed ? 0.14 : 0.25)
						: Color.clear
				)
		)
	}
}

private struct MicroSidebarRow: View {
	let action: MicroSidebarAction
	let isFocused: Bool

	var body: some View {
		HStack(spacing: 8) {
			Image(nsImage: action.icon)
				.resizable()
				.frame(width: 16, height: 16)

			VStack(alignment: .leading, spacing: 1) {
				Text(action.title)
					.font(.system(size: 12, weight: .medium))
					.lineLimit(1)
				if let subtitle = action.subtitle, !subtitle.isEmpty {
					Text(subtitle)
						.font(.system(size: 10, design: .monospaced))
						.foregroundStyle(.secondary)
						.lineLimit(1)
						.truncationMode(.tail)
				}
			}

			Spacer(minLength: 4)

			if let num = action.shortcutNumber {
				Text("⌘\(num)")
					.font(.system(size: 10.5, weight: .semibold, design: .monospaced))
					.padding(.horizontal, 5)
					.padding(.vertical, 2)
					.background(Color.primary.opacity(0.08))
					.clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
			} else if let hint = action.shortcutHint {
				Text(hint)
					.font(.system(size: 10.5, weight: .medium))
					.foregroundStyle(.secondary)
			}
		}
		.padding(.horizontal, 8)
		.padding(.vertical, 5)
		.background(
			RoundedRectangle(cornerRadius: 7, style: .continuous)
				.fill(isFocused ? Color.accentColor.opacity(0.24) : Color.primary.opacity(0.03))
		)
		.overlay(
			RoundedRectangle(cornerRadius: 7, style: .continuous)
				.strokeBorder(isFocused ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1)
		)
	}
}

private struct DirectorySummaryCard: View {
	let summary: DirectorySummary

	var body: some View {
		VStack(alignment: .leading, spacing: 6) {
			HStack {
				Text("DIRECTORY SUMMARY")
					.font(.system(size: 9.5, weight: .semibold))
					.foregroundStyle(.secondary)
				Spacer()
				if summary.isScanning {
					ProgressView()
						.controlSize(.mini)
				} else {
					Text(summary.formattedSize)
						.font(.system(size: 11, weight: .semibold, design: .monospaced))
				}
			}

			if !summary.isScanning {
				Text("\(summary.fileCount) files, \(summary.subdirectoryCount) folders\(summary.wasTruncated ? " (capped)" : "")")
					.font(.system(size: 10.5))
					.foregroundStyle(.secondary)

				if !summary.breakdown.isEmpty {
					GeometryReader { geo in
						HStack(spacing: 1) {
							ForEach(summary.breakdown) { entry in
								let width = max(2, geo.size.width * entry.fraction)
								Rectangle()
									.fill(entry.category.color)
									.frame(width: width)
							}
						}
					}
					.frame(height: 7)
					.clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))

					LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 3) {
						ForEach(summary.breakdown.prefix(6)) { entry in
							HStack(spacing: 4) {
								Circle()
									.fill(entry.category.color)
									.frame(width: 6, height: 6)
								Text(entry.category.rawValue)
									.font(.system(size: 10))
									.lineLimit(1)
								Spacer(minLength: 2)
								Text("\(Int((entry.fraction * 100).rounded()))%")
									.font(.system(size: 9.5, design: .monospaced))
									.foregroundStyle(.secondary)
							}
						}
					}
				}
			}
		}
		.padding(8)
		.background(Color.primary.opacity(0.04))
		.clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
	}
}

private struct CommandOutputDrawerView: View {
	let commandRunner: CommandRunnerService

	var body: some View {
		VStack(spacing: 0) {
			HStack(spacing: 8) {
				if commandRunner.isRunning {
					ProgressView()
						.controlSize(.small)
				} else if let code = commandRunner.exitCode {
					Circle()
						.fill(code == 0 ? Color.green : Color.red)
						.frame(width: 8, height: 8)
				}

				Text("$ \(commandRunner.activeCommand)")
					.font(.system(size: 11.5, weight: .semibold, design: .monospaced))
					.lineLimit(1)

				if let dir = commandRunner.workingDirectory {
					Text("in \(dir.lastPathComponent)")
						.font(.system(size: 11))
						.foregroundStyle(.secondary)
						.lineLimit(1)
				}

				Spacer()

				if let code = commandRunner.exitCode, !commandRunner.isRunning {
					let elapsed = commandRunner.duration.map { String(format: " (%.2fs)", $0) } ?? ""
					Text("Exit \(code)\(elapsed)")
						.font(.system(size: 10.5, design: .monospaced))
						.foregroundStyle(code == 0 ? .green : .red)
				}

				if commandRunner.isRunning {
					Button("Stop") { commandRunner.cancel() }
						.buttonStyle(.bordered)
						.controlSize(.mini)
				} else {
					Button("Rerun") { commandRunner.rerun() }
						.buttonStyle(.bordered)
						.controlSize(.mini)
				}

				Button("Copy") {
					NSPasteboard.general.clearContents()
					NSPasteboard.general.setString(commandRunner.outputText, forType: .string)
				}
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
			.padding(.horizontal, 12)
			.padding(.vertical, 6)
			.background(Color.primary.opacity(0.04))

			ScrollViewReader { proxy in
				ScrollView {
					Text(commandRunner.outputText.isEmpty ? "Running…" : commandRunner.outputText)
						.font(.system(size: 11, design: .monospaced))
						.frame(maxWidth: .infinity, alignment: .leading)
						.textSelection(.enabled)
						.padding(10)
						.id("output-bottom")
				}
				.onChange(of: commandRunner.outputText) { _, _ in
					proxy.scrollTo("output-bottom", anchor: .bottom)
				}
			}
		}
	}
}
