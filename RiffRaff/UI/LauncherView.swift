import AppKit
import SwiftUI

/// Primary floating Alfred-style launcher window view with micro-sidebar and output drawer.
struct LauncherView: View {
	let configStore: ConfigStore
	@Bindable var queryRouter: QueryRouter
	let sidebarBuilder: MicroSidebarBuilder
	let directorySummary: DirectorySummaryService
	let commandRunner: CommandRunnerService
	let processTracker: LaunchedProcessTracker
	let feedback: LauncherFeedback
	let onSizeChange: (Bool, Bool, Bool) -> Void
	let onDismiss: (Bool) -> Void
	let onOpenSettings: () -> Void

	@State private var selectedResultIndex: Int = 0
	@State private var selectedResultManually = false
	@State private var pendingSearchSubmit: String?
	@State private var isSidebarFocused: Bool = false
	@State private var selectedSidebarIndex: Int = 0
	@State private var sidebarActions: [MicroSidebarAction] = []
	@State private var lastQuery: String = ""
	@State private var shellOrigin: (query: String, itemID: String?)?
	@State private var contextOrigin: (query: String, itemID: String)?
	@State private var restoredSelectionID: String?
	@State private var runningAppState: SelectedAppState?
	@State private var inputHistory = LauncherInputHistory(
		fileURL: ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
			? LauncherInputHistory.defaultHistoryURL()
			: nil
	)

	private struct SelectedAppState: Equatable {
		let instance: AppInstance
		let hidden: Bool
	}

	private var scale: CGFloat {
		configStore.config.uiScaleFactor
	}

	private var fieldScale: CGFloat {
		configStore.config.searchFieldScaleFactor
	}

	private var selectedItem: LauncherItem? {
		guard queryRouter.results.indices.contains(selectedResultIndex) else { return nil }
		return queryRouter.results[selectedResultIndex]
	}

	var body: some View {
		VStack(spacing: 0) {
			searchBar
			if let message = feedback.message {
				feedbackBanner(message)
			}

			if !queryRouter.results.isEmpty {
				Divider()
					.opacity(0.45)

				HStack(spacing: 0) {
					resultsList
						.frame(minWidth: 260, idealWidth: 390 * scale, maxWidth: .infinity)
						.layoutPriority(1)

					Divider()
						.opacity(0.45)

					microSidebar
						.frame(width: 330 * scale)
				}
				.frame(maxHeight: .infinity)

				if case .internalCommand(let internalQuery) = queryRouter.mode {
					Divider()
						.opacity(0.45)

					internalCommandHintBar(for: internalQuery)
				}
			}

			if commandRunner.isDrawerVisible {
				Divider()
					.opacity(0.45)

				CommandOutputDrawerView(commandRunner: commandRunner)
					.frame(height: 180 * scale)
			}
		}
		.environment(\.uiScale, scale)
		.background(.ultraThickMaterial)
		.clipShape(RoundedRectangle(cornerRadius: 14 * scale, style: .continuous))
		.overlay(
			RoundedRectangle(cornerRadius: 14 * scale, style: .continuous)
				.strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
		)
		.onChange(of: queryRouter.results) { oldResults, newResults in
			let currentQuery = queryRouter.query
			let sameQuery = currentQuery == lastQuery
			lastQuery = currentQuery
			if !sameQuery { selectedResultManually = false }
			let previousID = oldResults.indices.contains(selectedResultIndex) ? oldResults[selectedResultIndex].id : nil
			let defaultedToWeb: Bool
			if let first = oldResults.first, case .utility(.webSearch) = first.kind {
				defaultedToWeb = !selectedResultManually && !isSidebarFocused
			} else {
				defaultedToWeb = false
			}
			let wantedID = restoredSelectionID ?? (sameQuery && !defaultedToWeb ? previousID : nil)
			if let index = Self.resultIndex(for: wantedID, in: newResults) {
				selectedResultIndex = index
				restoredSelectionID = nil
				syncSelectionSideEffects(for: newResults[index], resetSidebarFocus: !sameQuery)
			} else {
				selectedResultIndex = 0
				syncSelectionSideEffects(for: newResults.first)
			}
			updateSize()
		}
		.onChange(of: commandRunner.isDrawerVisible) { _, _ in updateSize() }
		.onChange(of: configStore.config) { _, config in
			inputHistory.applyConfig(config)
			queryRouter.syncFavicons()
			syncSelectionSideEffects(for: selectedItem, resetSidebarFocus: false)
		}
		.onReceive(NotificationCenter.default.publisher(for: .riffRaffClearInputHistory)) { _ in
			inputHistory.clear()
		}
		.onChange(of: queryRouter.query) { _, input in
			inputHistory.inputChanged(to: input)
			if pendingSearchSubmit != input { pendingSearchSubmit = nil }
		}
		.onChange(of: queryRouter.isSearchingSpotlight) { _, searching in
			if !searching { completePendingSearch() }
		}
		.task(id: pendingSearchSubmit) {
			guard pendingSearchSubmit != nil else { return }
			try? await Task.sleep(for: .milliseconds(750))
			if !Task.isCancelled { completePendingSearch() }
		}
		.onChange(of: feedback.message != nil) { _, _ in updateSize() }
		.onReceive(NotificationCenter.default.publisher(for: .riffRaffDidShowLauncher)) { _ in
			if queryRouter.query.isEmpty {
				inputHistory.endBrowsing()
				clearShellContext()
				contextOrigin = nil
				restoredSelectionID = nil
			}
		}
		.task {
			while !Task.isCancelled {
				refreshLiveSelection()
				try? await Task.sleep(for: .milliseconds(400))
			}
		}
	}

	static func resultIndex(for id: String?, in results: [LauncherItem]) -> Int? {
		guard let id else { return nil }
		return results.firstIndex { $0.id == id }
	}

	private func updateSize() {
		onSizeChange(!queryRouter.results.isEmpty, commandRunner.isDrawerVisible, feedback.message != nil)
	}

	private func refreshLiveSelection() {
		queryRouter.refreshProcesses()
		let app: NSRunningApplication?
		switch selectedItem?.kind {
		case .application:
			app = selectedItem?.url.flatMap { processTracker.runningApplication(forAppURL: $0) }
		case .runningApp(let instance):
			app = instance.resolve()
		default:
			app = nil
		}
		let state = app.flatMap { live in AppInstance(live).map { SelectedAppState(instance: $0, hidden: live.isHidden) } }
		if state != runningAppState {
			runningAppState = state
			syncSelectionSideEffects(for: selectedItem, resetSidebarFocus: false)
		}
	}

	private func internalCommandHintBar(for internalQuery: String) -> some View {
		let hint = InternalCommandHints.footer(for: internalQuery)
		return VStack(alignment: .leading, spacing: 4 * scale) {
			HStack(spacing: 8 * scale) {
				Text(hint.category.uppercased())
					.font(.system(size: 9.5 * scale, weight: .semibold))
					.foregroundStyle(.secondary)
					.fixedSize()

				ScrollView(.horizontal, showsIndicators: false) {
					HStack(spacing: 5 * scale) {
						ForEach(hint.chips) { chip in
							Button {
								feedback.show(nil)
								restoredSelectionID = nil
								queryRouter.query = chip.insertionText
							} label: {
								Text(chip.label)
									.font(.system(size: 11 * scale, weight: chip.isActive ? .semibold : .medium, design: .monospaced))
									.padding(.horizontal, 7 * scale)
									.padding(.vertical, 2 * scale)
									.background(chip.isActive ? Color.accentColor.opacity(0.20) : Color.primary.opacity(0.06))
									.foregroundStyle(chip.isActive ? Color.accentColor : Color.primary.opacity(0.85))
									.clipShape(RoundedRectangle(cornerRadius: 5 * scale, style: .continuous))
							}
							.buttonStyle(.plain)
						}
					}
				}
			}

			if let syntaxTip = hint.syntaxTip {
				Text(syntaxTip)
					.font(.system(size: 10 * scale))
					.foregroundStyle(.secondary)
					.lineLimit(1)
					.truncationMode(.tail)
			}
		}
		.padding(.horizontal, 12 * scale)
		.padding(.vertical, 6 * scale)
		.background(Color.primary.opacity(0.025))
	}

	private func feedbackBanner(_ message: String) -> some View {
		HStack {
			ScrollView {
				Text(message)
					.font(.system(size: 12 * scale, weight: feedback.isConfirmation ? .semibold : .regular))
					.frame(maxWidth: .infinity, alignment: .leading)
					.padding(.horizontal, 16 * scale)
					.padding(.vertical, 8 * scale)
					.textSelection(.enabled)
			}
			if let title = feedback.confirmationTitle {
				Button(title) { _ = feedback.submitConfirmation() }
					.padding(.trailing, 16 * scale)
			}
		}
		.frame(maxHeight: min(CGFloat(message.split(separator: "\n").count) * 18 + 20, 100) * scale)
		.background(Color.accentColor.opacity(0.09))
	}

	private var searchBar: some View {
		HStack(spacing: 10 * scale) {
			Group {
				if queryRouter.isSearchingSpotlight {
					ProgressView()
						.controlSize(.small)
				} else {
					Image(systemName: queryRouter.mode.badgeTitle == nil ? "magnifyingglass" : "bolt.fill")
						.font(.system(size: 17 * scale, weight: .medium))
						.foregroundStyle(.secondary)
				}
			}
			.frame(width: 22 * scale, height: 22 * scale)

			if let badge = queryRouter.mode.badgeTitle {
				Text(badge)
					.font(.system(size: 12 * scale, weight: .semibold, design: .rounded))
					.padding(.horizontal, 8 * scale)
					.padding(.vertical, 3 * scale)
					.background(Color.accentColor.opacity(0.18))
					.foregroundStyle(Color.accentColor)
					.clipShape(RoundedRectangle(cornerRadius: 6 * scale, style: .continuous))
			}

			SearchField(
				text: Binding(get: { queryRouter.query }, set: { value in
					feedback.show(nil)
					if !value.trimmingCharacters(in: .whitespaces).hasPrefix("!") {
						clearShellContext()
					}
					restoredSelectionID = nil
					queryRouter.query = value
					if !queryRouter.hasContextTarget { contextOrigin = nil }
				}),
				placeholder: "Launch apps, files, !shell, @help, or ~/ path…",
				scale: fieldScale,
				handlers: makeKeyHandlers()
			)
			.frame(height: 30 * fieldScale)

			if queryRouter.showExcludedItems {
				Text("Hidden Paths (⌘.)")
					.font(.system(size: 11 * scale, weight: .semibold))
					.foregroundStyle(.orange)
					.padding(.horizontal, 6 * scale)
					.padding(.vertical, 3 * scale)
					.background(Color.orange.opacity(0.14))
					.clipShape(RoundedRectangle(cornerRadius: 5 * scale, style: .continuous))
			}

			if !queryRouter.results.isEmpty {
				Text(isSidebarFocused ? "Sidebar  ← back" : "Tab / ⌘1–9")
					.font(.system(size: 11 * scale, weight: .medium))
					.foregroundStyle(.tertiary)
					.padding(.horizontal, 6 * scale)
					.padding(.vertical, 3 * scale)
					.background(Color.primary.opacity(0.05))
					.clipShape(RoundedRectangle(cornerRadius: 5 * scale, style: .continuous))
			}
		}
		.padding(.horizontal, 16 * scale)
		.frame(height: (30 * fieldScale) + (32 * scale))
	}

	private var resultsList: some View {
		ScrollViewReader { proxy in
			ScrollView {
				LazyVStack(spacing: 2) {
					ForEach(Array(queryRouter.results.enumerated()), id: \.element.id) { index, item in
						let runningApp = (item.kind == .application) ? item.url.flatMap { processTracker.runningApplication(forAppURL: $0) } : nil
						let launchedHere = runningApp.map { processTracker.wasLaunchedByRiffRaff(runningApp: $0) } ?? false
						LauncherResultRow(
							item: item,
							isSelected: index == selectedResultIndex,
							isDimmed: isSidebarFocused && index == selectedResultIndex,
							isRunning: runningApp != nil,
							launchedByRiffRaff: launchedHere
						)
						.id(item.id)
						.contentShape(Rectangle())
						.onTapGesture {
							if selectedResultIndex == index {
								executePrimarySelected()
							} else {
								if feedback.isConfirmation { feedback.show(nil) }
								restoredSelectionID = nil
								selectResult(at: index)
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
		ScrollViewReader { proxy in
			ScrollView {
				VStack(alignment: .leading, spacing: 10 * scale) {
					if let item = selectedItem {
						HStack(spacing: 8 * scale) {
							Image(nsImage: item.icon)
								.resizable()
								.frame(width: 24 * scale, height: 24 * scale)
							VStack(alignment: .leading, spacing: 1) {
								Text(item.title)
									.font(.system(size: 12 * scale, weight: .semibold))
									.lineLimit(1)
								Text(item.subtitle)
									.font(.system(size: 10 * scale))
									.foregroundStyle(.secondary)
									.lineLimit(1)
									.truncationMode(.middle)
							}
						}
						.padding(.horizontal, 4 * scale)

						if case .utility(.copyToolText(_, let colour?)) = item.kind {
							RoundedRectangle(cornerRadius: 6 * scale)
								.fill(Color(.sRGB, red: Double(colour.red) / 255, green: Double(colour.green) / 255,
									blue: Double(colour.blue) / 255, opacity: Double(colour.alpha) / 255))
								.frame(height: 42 * scale)
								.overlay(RoundedRectangle(cornerRadius: 6 * scale).strokeBorder(.secondary.opacity(0.25)))
								.accessibilityLabel("Colour swatch")
								.padding(.horizontal, 4 * scale)
						}
						if let details = item.details {
							Text(details)
								.font(.system(size: 11 * scale))
								.frame(maxWidth: .infinity, alignment: .leading)
								.textSelection(.enabled)
								.padding(.horizontal, 4 * scale)
						}

						let grouped = groupedSidebarActions()
						ForEach(grouped, id: \.section) { group in
							VStack(alignment: .leading, spacing: 3 * scale) {
								Text(group.section.rawValue.uppercased())
									.font(.system(size: 9.5 * scale, weight: .semibold))
									.foregroundStyle(.secondary)
									.padding(.horizontal, 6 * scale)
									.padding(.top, 2 * scale)

								ForEach(group.items, id: \.action.id) { entry in
									MicroSidebarRow(
										action: entry.action,
										isFocused: isSidebarFocused && entry.flatIndex == selectedSidebarIndex
									)
									.id(entry.action.id)
									.contentShape(Rectangle())
									.onTapGesture {
										performSidebarAction(entry.action)
									}
								}
							}
						}
						if item.kind == .directory, let summary = directorySummary.currentSummary {
							DirectorySummaryCard(summary: summary)
						}

					}
				}
				.padding(10)
			}
			.onChange(of: selectedSidebarIndex) { _, index in
				if isSidebarFocused, sidebarActions.indices.contains(index) {
					proxy.scrollTo(sidebarActions[index].id)
				}
			}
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

	private func syncSelectionSideEffects(for item: LauncherItem?, resetSidebarFocus: Bool = true) {
		guard let item else {
			sidebarActions = []
			directorySummary.clear()
			return
		}

		sidebarActions = sidebarBuilder.buildActions(for: item, webSearchTerms: queryRouter.webSearchTerms, editShell: editShellHistory,
			browseGit: { _ = browseGit(for: $0) }) {
			onDismiss(false)
		}
		if resetSidebarFocus || selectedSidebarIndex >= sidebarActions.count {
			selectedSidebarIndex = 0
			if resetSidebarFocus {
				isSidebarFocused = false
			}
		}

		if item.kind == .directory, let url = item.url {
			directorySummary.summarize(directoryURL: url)
		} else {
			directorySummary.clear()
		}
	}

	private func executePrimarySelected(waitForLocalSearch: Bool = false) {
		if feedback.submitConfirmation() { return }
		if isSidebarFocused, sidebarActions.indices.contains(selectedSidebarIndex) {
			performSidebarAction(sidebarActions[selectedSidebarIndex])
			return
		}
		guard let item = selectedItem else { return }
		if waitForLocalSearch, !selectedResultManually, queryRouter.isSearchingSpotlight,
			case .utility(.webSearch) = item.kind {
			pendingSearchSubmit = queryRouter.query
			return
		}
		executeResult(item)
	}

	private func recordCurrentInput() {
		let input = queryRouter.query
		let config = configStore.config
		let mode = QueryRouter.classifyMode(
			query: input,
			keywords: config.keywords,
			clipboardKeyword: config.clipboardKeyword,
			clipboardEnabled: config.clipboardHistoryEnabled
		)
		guard let category = mode.historyCategory else { return }
		inputHistory.record(input, category: category, config: config)
	}

	private func executeResult(_ item: LauncherItem) {
		pendingSearchSubmit = nil
		recordCurrentInput()
		sidebarBuilder.executePrimary(item: item, editShell: editShellHistory) {
			onDismiss(false)
		}
	}

	private func completePendingSearch() {
		guard pendingSearchSubmit == queryRouter.query, let best = queryRouter.results.first else { return }
		executeResult(best)
	}

	private func performSidebarAction(_ action: MicroSidebarAction) {
		pendingSearchSubmit = nil
		recordCurrentInput()
		action.perform()
	}

	private func recallOlderInput() -> Bool {
		guard !feedback.isConfirmation, let input = inputHistory.older(from: queryRouter.query) else { return false }
		queryRouter.query = input
		return true
	}

	private func recallNewerInput() -> Bool {
		guard !feedback.isConfirmation, let input = inputHistory.newer() else { return false }
		queryRouter.query = input
		return true
	}

	private func selectResult(at index: Int) {
		pendingSearchSubmit = nil
		selectedResultManually = true
		selectedResultIndex = index
		syncSelectionSideEffects(for: selectedItem)
	}

	private func editShellHistory(_ executable: String) {
		enterShell(in: configStore.config.resolvedShellWorkingDirectory(),
			command: ShellCommandService.historyCommand(for: executable))
	}

	@discardableResult
	private func browseGit(for item: LauncherItem) -> Bool {
		guard [.application, .file, .directory].contains(item.kind), let url = item.url, url.isFileURL else { return false }
		beginContext(for: item, url: url, search: queryRouter.searchGit)
		return true
	}

	private func beginContext(for item: LauncherItem, url: URL, search: (URL) -> Void) {
		feedback.show(nil)
		contextOrigin = (queryRouter.query, item.id)
		restoredSelectionID = nil
		search(url)
	}

	private func clearShellContext() {
		shellOrigin = nil
		queryRouter.setShellDirectory(nil)
	}

	private func enterShell(in directory: URL, command: String = "") {
		if !queryRouter.query.trimmingCharacters(in: .whitespaces).hasPrefix("!"), !queryRouter.query.isEmpty {
			shellOrigin = (queryRouter.query, selectedItem?.id)
		}
		restoredSelectionID = nil
		queryRouter.setShellDirectory(directory)
		queryRouter.query = command.isEmpty ? "!" : "!\(command)"
		feedback.show(nil)
	}

	private func targetFinderFolder() {
		let command: String
		if case .shellCommand = queryRouter.mode {
			let input = queryRouter.query.drop(while: { $0.isWhitespace })
			command = String(input.dropFirst())
		} else {
			command = ""
		}
		feedback.isTargetingFinder = true
		defer {
			NSApp.windows.first(where: { $0 is LauncherPanel && $0.isVisible })?.makeKeyAndOrderFront(nil)
			feedback.isTargetingFinder = false
		}
		do {
			enterShell(in: try FinderFolder.frontWindowDirectory(), command: command)
		} catch {
			feedback.show(error.localizedDescription)
		}
	}


	private func makeKeyHandlers() -> SearchFieldKeyHandlers {
		SearchFieldKeyHandlers(
			onMoveUp: {
				if !isSidebarFocused, (queryRouter.mode == .empty || inputHistory.isBrowsing), recallOlderInput() { return }
				if feedback.isConfirmation { feedback.show(nil) }
				restoredSelectionID = nil
				if isSidebarFocused {
					if selectedSidebarIndex > 0 {
						selectedSidebarIndex -= 1
					}
				} else if !queryRouter.results.isEmpty {
					selectResult(at: (selectedResultIndex - 1 + queryRouter.results.count) % queryRouter.results.count)
				}
			},
			onMoveDown: {
				if !isSidebarFocused, recallNewerInput() { return }
				if feedback.isConfirmation { feedback.show(nil) }
				restoredSelectionID = nil
				if isSidebarFocused {
					if selectedSidebarIndex + 1 < sidebarActions.count {
						selectedSidebarIndex += 1
					}
				} else if !queryRouter.results.isEmpty {
					selectResult(at: (selectedResultIndex + 1) % queryRouter.results.count)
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
				if case .shellCommand(let command) = queryRouter.mode,
				   !command.contains(where: { $0.isWhitespace }) {
					if let completed = queryRouter.completeShell(selectedItem: selectedItem) {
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
				executePrimarySelected(waitForLocalSearch: true)
			},
			onSearchWeb: {
				guard !feedback.isConfirmation, let item = queryRouter.webSearchResult else { return }
				executeResult(item)
			},
			onHistoryBack: { recallOlderInput() },
			onHistoryForward: { recallNewerInput() },
			onCancel: {
				if pendingSearchSubmit != nil {
					pendingSearchSubmit = nil
					return
				}
				if feedback.cancelProgress() {
					return
				} else if feedback.isConfirmation {
					feedback.show(nil)
				} else if commandRunner.isDrawerVisible {
					commandRunner.closeDrawer()
				} else if case .shellCommand = queryRouter.mode, let origin = shellOrigin {
					clearShellContext()
					feedback.show(nil)
					restoredSelectionID = origin.itemID
					queryRouter.query = origin.query
				} else if queryRouter.hasContextTarget, let origin = contextOrigin {
					contextOrigin = nil
					restoredSelectionID = origin.itemID
					queryRouter.query = origin.query
				} else if let origin = queryRouter.portInspectionOrigin {
					restoredSelectionID = origin.itemID
					queryRouter.query = origin.query
				} else if isSidebarFocused {
					isSidebarFocused = false
				} else {
					if case .internalCommand(let argument) = queryRouter.mode,
					   !argument.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
						recordCurrentInput()
					}
					clearShellContext()
					onDismiss(true)
				}
			},
			onBang: {
				guard selectedItem?.kind == .directory, let url = selectedItem?.url else { return false }
				enterShell(in: url)
				return true
			},
			onEquals: {
				guard !feedback.isConfirmation, let result = queryRouter.evaluateCalculation() else { return false }
				pendingSearchSubmit = nil
				recordCurrentInput()
				queryRouter.query = result
				return true
			},
			onFinderFolder: { targetFinderFolder() },
			onBrowseWorkflows: {
				guard let item = selectedItem, item.kind == .file || item.kind == .directory, let url = item.url else { return false }
				beginContext(for: item, url: url, search: queryRouter.searchWorkflows)
				return true
			},
			onBrowseFileTools: {
				guard let item = selectedItem, item.kind == .file, let url = item.url else { return false }
				beginContext(for: item, url: url, search: queryRouter.searchFileTools)
				return true
			},
			onBrowseGit: {
				guard let item = selectedItem else { return false }
				return browseGit(for: item)
			},
			onCommandDigit: { digit in
				guard !feedback.isConfirmation else { return true }
				if let action = sidebarActions.first(where: { $0.shortcutNumber == digit }) {
					performSidebarAction(action)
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
				if feedback.isConfirmation && ["q", "h", "k"].contains(key) { return true }
				if key == "," {
					onOpenSettings()
					return true
				}
				if key == "." {
					queryRouter.showExcludedItems.toggle()
					return true
				}
				guard let item = selectedItem else { return false }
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
					if case .shellCommand = item.kind, let action = sidebarActions.first(where: { $0.id.hasPrefix("shell-term:") }) {
						action.perform()
						return true
					}
					if item.kind == .directory, let url = item.url {
						commandRunner.openInTerminal(directoryURL: url)
						onDismiss(false)
						return true
					}
					if item.kind == .file, let url = item.url {
						commandRunner.openInTerminal(directoryURL: url.deletingLastPathComponent())
						onDismiss(false)
						return true
					}
				case "y":
					if item.kind == .file, let url = item.url {
						QuickLookController.shared.preview(url: url)
						return true
					}
				case "q":
					if let action = sidebarActions.first(where: { $0.id.hasPrefix("app-quit:") }) {
						action.perform()
						return true
					}
				case "h":
					if let action = sidebarActions.first(where: { $0.id.hasPrefix("app-hide:") }) {
						action.perform()
						return true
					}
				case "k":
					if let action = sidebarActions.first(where: { $0.id.hasPrefix("app-force-quit:") }) {
						action.perform()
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
