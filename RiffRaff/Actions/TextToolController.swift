import AppKit

final class TextToolController {
	private let feedback: LauncherFeedback
	private let operations: LauncherOperations

	init(feedback: LauncherFeedback, operations: LauncherOperations) {
		self.feedback = feedback
		self.operations = operations
	}

	func perform(_ request: TextToolRequest) {
		switch request {
		case .password(let spec):
			operations.run("Generating a password…", work: { try await PasswordGenerator.generate(spec) }) { [weak self] password, _ in
				let pasteboard = NSPasteboard.general
				pasteboard.clearContents()
				let copied = pasteboard.writeObjects([Self.passwordItem(password)])
				self?.feedback.show(copied ? "Password copied to the clipboard." : "Riff-Raff couldn’t copy the password.")
			}
		case .regex(let engine, let pattern):
			guard let clipboard = clipboardText() else { return }
			operations.run("Testing regular expression…", work: {
				try await ClipboardRegex.test(pattern, engine: engine, clipboard: clipboard)
			}) { [weak self] text, owner in
				self?.showClipboardPreview(title: "\(engine.title) Regex", body: text, owner: owner)
			}
		case .diff(let file):
			guard let clipboard = clipboardText() else { return }
			operations.run("Comparing file and clipboard…", work: {
				try await TextFileDiff.compare(file, clipboard: clipboard)
			}) { [weak self] text, owner in
				self?.showClipboardPreview(title: "Diff · \(file.lastPathComponent)", body: text, owner: owner)
			}
		}
	}

	private func showClipboardPreview(title: String, body: String, owner: UUID?) {
		operations.preview(title: title, body: body, verbatim: true, owner: owner) { [weak self] in
			let pasteboard = NSPasteboard.general
			pasteboard.clearContents()
			let copied = pasteboard.writeObjects([Self.transientItem(body)])
			self?.feedback.show(copied ? "Copied to the clipboard." : "Riff-Raff couldn’t copy the result.")
		}
	}

	private func clipboardText() -> String? {
		guard let text = NSPasteboard.general.string(forType: .string) else {
			feedback.show("There’s no text on the clipboard.")
			return nil
		}
		return text
	}

	static func passwordItem(_ value: String) -> NSPasteboardItem {
		let item = transientItem(value)
		item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
		return item
	}

	private static func transientItem(_ value: String) -> NSPasteboardItem {
		let item = NSPasteboardItem()
		item.setString(value, forType: .string)
		item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
		return item
	}
}
