import AppKit
import Foundation

final class SystemToolController {
	private let config: ConfigStore
	private let router: QueryRouter
	private let feedback: LauncherFeedback
	private let operations: LauncherOperations
	private let dismiss: () -> Void
	private let focusLauncher: () -> Void
	private let pressure = MemoryPressureMonitor()
	private var displayTimeout: Task<Void, Never>?

	init(config: ConfigStore, router: QueryRouter, feedback: LauncherFeedback, operations: LauncherOperations,
		 dismiss: @escaping () -> Void, focusLauncher: @escaping () -> Void) {
		self.config = config
		self.router = router
		self.feedback = feedback
		self.operations = operations
		self.dismiss = dismiss
		self.focusLauncher = focusLauncher
	}

	func perform(_ action: SystemAction) {
		switch action {
		case .scan(let list):
			scan(list)
		case .memory:
			let latest = pressure.latest
			operations.run("Reading memory statistics…", work: { await SystemHealth.memory(pressure: latest) }) { [weak self] text, owner in
				self?.operations.preview(title: "Memory", body: text, owner: owner)
			}
		case .battery:
			operations.run("Reading battery and power state…", work: { await SystemHealth.battery() }) { [weak self] text, owner in
				self?.operations.preview(title: "Battery and Power", body: text, owner: owner)
			}
		case .eject(let volume):
			operations.cancel()
			feedback.confirm("Eject \(volume.name)?\n\(volume.url.path)") { [weak self] in
				self?.eject(volume)
			}
		case .previewDisplay(let display, let mode):
			previewDisplay(display, mode)
		case .displaysSettings:
			cancelDisplayPreview()
			let settings = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension")!
			if NSWorkspace.shared.open(settings) { dismiss() }
			else { feedback.show("Open Displays in System Settings.") }
		case .setAudio(let device):
			operations.run("Setting default audio \(device.direction.rawValue)…", work: {
				try await AudioDevices.setDefault(device)
				return try? await AudioDevices.list()
			}) { [weak self] devices, _ in
				if let devices { self?.router.displaySystemSnapshot(.audio(devices), for: .audio) }
				else { self?.router.resetSystemSnapshot() }
				self?.feedback.show("Default \(device.direction.rawValue) set to \(device.name).")
			}
		case .shortcut(let key, let name):
			runShortcut(key: key, name: name)
		}
	}

	func cancelDisplayPreview() {
		if feedback.confirmationTitle == "Keep" { feedback.show(nil) }
	}

	private func scan(_ list: SystemList) {
		var names: [CGDirectDisplayID: String] = [:]
		if list == .displays {
			for screen in NSScreen.screens {
				if let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
					names[id.uint32Value] = screen.localizedName
				}
			}
		}
		operations.run("Reading macOS devices…", work: { () async throws -> SystemSnapshot in
			switch list {
			case .disk, .eject: .volumes(try await SystemHealth.volumes())
			case .displays: .displays(try await DisplayModes.list(names: names))
			case .audio: .audio(try await AudioDevices.list())
			}
		}) { [weak self] snapshot, _ in
			self?.router.displaySystemSnapshot(snapshot, for: list)
		}
	}

	private func eject(_ volume: MountedVolume) {
		operations.run("Ejecting \(volume.name)…", work: {
			try await SystemHealth.eject(volume)
			return try? await SystemHealth.volumes()
		}) { [weak self] volumes, _ in
			if let volumes { self?.router.displaySystemSnapshot(.volumes(volumes), for: .eject) }
			else { self?.router.resetSystemSnapshot() }
			self?.feedback.show("Ejected \(volume.name).")
		}
	}

	private func previewDisplay(_ display: DisplayIdentity, _ mode: DisplayResolution) {
		operations.cancel()
		cancelDisplayPreview()
		do {
			let preview = try DisplayModes.preview(mode, on: display)
			let deadline = ContinuousClock.now + .seconds(15)
			feedback.confirm("Previewing \(mode.description) for 15 seconds.", title: "Keep", cancel: { [weak self] in
				self?.restore(preview)
			}) { [weak self] in
				guard let self else { return }
				self.displayTimeout?.cancel()
				self.displayTimeout = nil
				do {
					guard ContinuousClock.now < deadline else {
						self.restore(preview)
						return
					}
					try DisplayModes.keep(preview)
					self.router.resetSystemSnapshot()
					self.feedback.show("Display mode kept for this session.")
				} catch {
					self.restore(preview)
					self.feedback.show(error.localizedDescription)
				}
			}
			displayTimeout = Task { [weak self] in
				try? await ContinuousClock().sleep(until: deadline)
				guard !Task.isCancelled, let self, self.feedback.confirmationTitle == "Keep" else { return }
				self.feedback.show(nil)
				if self.feedback.message == nil { self.feedback.show("Display preview expired. The previous mode was restored.") }
			}
		} catch {
			feedback.show(error.localizedDescription)
		}
	}

	private func restore(_ preview: DisplayModes.Preview) {
		displayTimeout?.cancel()
		displayTimeout = nil
		do {
			try DisplayModes.restore(preview)
			router.resetSystemSnapshot()
		} catch {
			feedback.show("Couldn’t restore the display mode. \(error.localizedDescription)")
		}
	}

	private func runShortcut(key: String, name: String) {
		guard MacShortcuts.name(for: key, mappings: config.config.macOSShortcuts) == name else {
			feedback.show("The Shortcut mapping changed. Check General Settings.")
			return
		}
		operations.run("Running \(name)…", work: { [weak self] in
			guard let self else { throw CancellationError() }
			let keepFocus = UUID()
			self.feedback.shortcutOperation = keepFocus
			defer {
				if self.feedback.shortcutOperation == keepFocus {
					if key == "hidden" && !Task.isCancelled { self.focusLauncher() }
					self.feedback.shortcutOperation = nil
				}
			}
			if key == "hidden" {
				try await MacShortcuts.requireFinderWindow()
				let deadline = ContinuousClock.now + .seconds(1)
				while NSWorkspace.shared.frontmostApplication?.bundleIdentifier != "com.apple.finder" {
					guard ContinuousClock.now < deadline else {
						throw SystemHealth.Failure.message("Finder didn’t become the frontmost app.")
					}
					try await Task.sleep(for: .milliseconds(50))
				}
			}
			try await MacShortcuts.run(name)
		}) { [weak self] _, _ in
			if key == "lock" || key == "desktop" { self?.dismiss() }
			else { self?.feedback.show("Shortcut completed.") }
		}
	}
}
