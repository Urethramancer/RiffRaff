import AppKit
import SwiftUI

/// Interactive button that records a global hotkey shortcut using a local key-down monitor.
struct HotKeyRecorderButton: View {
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
