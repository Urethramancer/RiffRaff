import Carbon
import Foundation

/// Registers and listens for a global Carbon hotkey without requiring Accessibility permissions.
final class HotKeyManager {
	private var hotKeyRef: EventHotKeyRef?
	private var registeredShortcut: HotKeyShortcut?
	private var eventHandlerRef: EventHandlerRef?
	var onTrigger: (() -> Void)?

	private static let hotKeySignature: OSType = 0x52524646 // 'RRFF'

	init(onTrigger: (() -> Void)? = nil) {
		self.onTrigger = onTrigger
		installEventHandler()
	}

	deinit {
		unregister()
		if let eventHandlerRef {
			RemoveEventHandler(eventHandlerRef)
		}
	}

	@discardableResult
	func register(_ shortcut: HotKeyShortcut) -> Bool {
		if shortcut == registeredShortcut { return true }

		// Keep the previous registration active until Carbon accepts the new one.
		var newRef: EventHotKeyRef?

		let hotKeyID = EventHotKeyID(signature: Self.hotKeySignature, id: 1)
		let status = RegisterEventHotKey(
			shortcut.keyCode,
			shortcut.modifiers,
			hotKeyID,
			GetApplicationEventTarget(),
			0,
			&newRef
		)

		guard status == noErr, let newRef else {
			NSLog("RiffRaff: RegisterEventHotKey failed with status %d", status)
			return false
		}
		unregister()
		hotKeyRef = newRef
		registeredShortcut = shortcut
		return true
	}

	func unregister() {
		if let hotKeyRef {
			UnregisterEventHotKey(hotKeyRef)
			self.hotKeyRef = nil
			registeredShortcut = nil
		}
	}

	private func installEventHandler() {
		var eventType = EventTypeSpec(
			eventClass: OSType(kEventClassKeyboard),
			eventKind: UInt32(kEventHotKeyPressed)
		)

		let userData = Unmanaged.passUnretained(self).toOpaque()
		let status = InstallEventHandler(
			GetApplicationEventTarget(),
			hotKeyCarbonCallback,
			1,
			&eventType,
			userData,
			&eventHandlerRef
		)

		if status != noErr {
			NSLog("RiffRaff: InstallEventHandler failed with status %d", status)
		}
	}

	fileprivate func handleHotKeyPressed() {
		onTrigger?()
	}
}

private nonisolated func hotKeyCarbonCallback(
	_ nextHandler: EventHandlerCallRef?,
	_ event: EventRef?,
	_ userData: UnsafeMutableRawPointer?
) -> OSStatus {
	guard let userData else { return noErr }
	let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
	Task { @MainActor in
		manager.handleHotKeyPressed()
	}
	return noErr
}
