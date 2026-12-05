import AppKit
import Carbon
import SwiftUI

/// Callbacks for keyboard navigation and direct shortcuts intercepted by `SearchField`.
struct SearchFieldKeyHandlers {
	var onMoveUp: () -> Void
	var onMoveDown: () -> Void
	var onMoveLeft: () -> Bool
	var onMoveRightAtEnd: () -> Bool
	var onTab: () -> Bool
	var onSubmit: () -> Void
	var onSearchWeb: () -> Void
	var onHistoryBack: () -> Bool
	var onHistoryForward: () -> Bool
	var onCancel: () -> Void
	var onBang: () -> Bool
	var onEquals: () -> Bool
	var onFinderFolder: () -> Void
	var onBrowseWorkflows: () -> Bool
	var onBrowseFileTools: () -> Bool
	var onBrowseGit: () -> Bool
	var onCommandDigit: (Int) -> Bool
	var onCommandUp: () -> Bool
	var onCommandKey: (String) -> Bool
}

/// Custom `NSTextField` supporting `⌘1–⌘9` and key shortcuts without AppKit menu beeps.
final class KeyInterceptingNSTextField: NSTextField {
	var keyHandlers: SearchFieldKeyHandlers?

	override func performKeyEquivalent(with event: NSEvent) -> Bool {
		guard window?.isKeyWindow == true else {
			return super.performKeyEquivalent(with: event)
		}

		let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
		if flags == [.command, .shift], let keyHandlers {
			switch event.charactersIgnoringModifiers?.lowercased() {
			case "f":
				keyHandlers.onFinderFolder()
				return true
			case "w":
				if keyHandlers.onBrowseWorkflows() { return true }
			case "e":
				if keyHandlers.onBrowseFileTools() { return true }
			case "g":
				if keyHandlers.onBrowseGit() { return true }
			default:
				break
			}
		}
		if flags == .command, let chars = event.charactersIgnoringModifiers {
			if let digit = Int(chars), (1...9).contains(digit) {
				if keyHandlers?.onCommandDigit(digit) == true {
					return true
				}
			}
			if event.keyCode == 126 { // Up Arrow
				if keyHandlers?.onCommandUp() == true {
					return true
				}
			}
			let lower = chars.lowercased()
			if lower == "r" || lower == "t" || lower == "y" || lower == "," || lower == "." || lower == "q" || lower == "h" || lower == "k" {
				if keyHandlers?.onCommandKey(lower) == true {
					return true
				}
			}
			if lower == "c" {
				// Preserve standard text copy if the user has an active selection inside the text field
				let hasSelection = (currentEditor()?.selectedRange.length ?? 0) > 0
				if !hasSelection, keyHandlers?.onCommandKey("c") == true {
					return true
				}
			}
		}

		return super.performKeyEquivalent(with: event)
	}
}

/// AppKit-backed search field providing zero-latency typing and deterministic key interception.
struct SearchField: NSViewRepresentable {
	@Binding var text: String
	let placeholder: String
	var scale: CGFloat = 1.0
	let handlers: SearchFieldKeyHandlers

	static func shouldEvaluateOnEquals(text: String, selectedRange: NSRange?) -> Bool {
		guard let selectedRange, selectedRange.length == 0, selectedRange.location > 0 else {
			return false
		}
		let nsText = text as NSString
		let prefixLength = min(selectedRange.location, nsText.length)
		return nsText.substring(to: prefixLength).contains(where: { !$0.isWhitespace })
	}

	func makeCoordinator() -> Coordinator {
		Coordinator(text: $text, handlers: handlers)
	}

	func makeNSView(context: Context) -> KeyInterceptingNSTextField {
		let field = KeyInterceptingNSTextField()
		field.isBordered = false
		field.isBezeled = false
		field.drawsBackground = false
		field.focusRingType = .none
		field.font = .systemFont(ofSize: 21 * scale, weight: .regular)
		field.textColor = .labelColor
		field.placeholderString = placeholder
		field.cell?.sendsActionOnEndEditing = false
		field.cell?.usesSingleLineMode = true
		field.cell?.lineBreakMode = .byTruncatingHead
		field.delegate = context.coordinator
		field.keyHandlers = handlers

		context.coordinator.observePanelShow(for: field)
		context.coordinator.interceptLauncherKeys(for: field)
		return field
	}

	func updateNSView(_ nsView: KeyInterceptingNSTextField, context: Context) {
		context.coordinator.handlers = handlers
		nsView.keyHandlers = handlers
		let targetFont = NSFont.systemFont(ofSize: 21 * scale, weight: .regular)
		if nsView.font?.pointSize != targetFont.pointSize {
			nsView.font = targetFont
		}
		if nsView.stringValue != text {
			nsView.stringValue = text
			if let editor = nsView.currentEditor() {
				editor.selectedRange = NSRange(location: (text as NSString).length, length: 0)
			}
		}
	}

	final class Coordinator: NSObject, NSTextFieldDelegate {
		@Binding var text: String
		var handlers: SearchFieldKeyHandlers
		private var showObserver: NSObjectProtocol?
		private var keyMonitor: Any?

		init(text: Binding<String>, handlers: SearchFieldKeyHandlers) {
			self._text = text
			self.handlers = handlers
		}

		deinit {
			if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
			if let showObserver {
				NotificationCenter.default.removeObserver(showObserver)
			}
		}

		func interceptLauncherKeys(for field: NSTextField) {
			keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak field] event in
				guard let self, let field, let window = field.window, event.window === window, window.isKeyWindow,
					window.firstResponder === field || window.firstResponder === field.currentEditor() else { return event }
				let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
				switch Int(event.keyCode) {
				case kVK_Return where modifiers == .command, kVK_ANSI_KeypadEnter where modifiers == .command:
					self.handlers.onSearchWeb()
					return nil
				case kVK_UpArrow where modifiers == .option:
					if self.handlers.onHistoryBack() { return nil }
				case kVK_DownArrow where modifiers == .option:
					if self.handlers.onHistoryForward() { return nil }
				default:
					break
				}
				if event.characters == "!", modifiers.intersection([.command, .control, .option]).isEmpty,
					self.handlers.onBang() { return nil }
				if event.characters == "=", modifiers.intersection([.command, .control, .option]).isEmpty,
					SearchField.shouldEvaluateOnEquals(text: field.stringValue, selectedRange: field.currentEditor()?.selectedRange),
					self.handlers.onEquals() { return nil }
				return event
			}
		}

		func observePanelShow(for field: NSTextField) {
			showObserver = NotificationCenter.default.addObserver(
				forName: .riffRaffDidShowLauncher,
				object: nil,
				queue: .main
			) { [weak field] _ in
				guard let field, let window = field.window else { return }
				window.makeFirstResponder(field)
				if let editor = field.currentEditor() {
					editor.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
				}
			}
		}

		func controlTextDidChange(_ obj: Notification) {
			guard let field = obj.object as? NSTextField else { return }
			if text != field.stringValue {
				text = field.stringValue
			}
		}

		func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
			switch commandSelector {
			case #selector(NSResponder.moveUp(_:)):
				handlers.onMoveUp()
				return true
			case #selector(NSResponder.moveDown(_:)):
				handlers.onMoveDown()
				return true
			case #selector(NSResponder.insertTab(_:)):
				return handlers.onTab()
			case #selector(NSResponder.insertNewline(_:)):
				handlers.onSubmit()
				return true
			case #selector(NSResponder.cancelOperation(_:)):
				handlers.onCancel()
				return true
			case #selector(NSResponder.moveLeft(_:)):
				return handlers.onMoveLeft()
			case #selector(NSResponder.moveRight(_:)):
				let range = textView.selectedRange()
				let length = (textView.string as NSString).length
				if range.location == length && range.length == 0 {
					return handlers.onMoveRightAtEnd()
				}
				return false
			default:
				return false
			}
		}
	}
}
