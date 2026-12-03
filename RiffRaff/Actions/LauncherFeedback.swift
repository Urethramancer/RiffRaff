import AppKit
import Observation

/// Inline feedback and Return-key confirmations for the current launcher selection.
@Observable
final class LauncherFeedback {
	private(set) var message: String?
	private(set) var isConfirmation = false
	private(set) var confirmationTitle: String?
	var isTargetingFinder = false
	var shortcutOperation: UUID?
	private(set) var isTrackingExit = false
	private var confirmation: (() -> Void)?
	private var cancelConfirmation: (() -> Void)?
	private var cancelOperation: (() -> Void)?
	private var revision = UUID()

	var hasActiveProgress: Bool { cancelOperation != nil }

	func show(_ message: String?) {
		let cancelConfirm = cancelConfirmation
		let cancelOp = cancelOperation
		cancelConfirmation = nil
		cancelOperation = nil
		revision = UUID()
		self.message = message
		isConfirmation = false
		confirmationTitle = nil
		isTrackingExit = false
		confirmation = nil
		cancelConfirm?()
		cancelOp?()
	}

	func showProgress(_ message: String, cancel: @escaping () -> Void) {
		show(message)
		cancelOperation = cancel
	}

	func cancelProgress() -> Bool {
		guard cancelOperation != nil else { return false }
		show(nil)
		return true
	}

	func confirm(_ message: String, title: String? = nil, cancel: (() -> Void)? = nil, action: @escaping () -> Void) {
		let instruction = title.map { "Return to \($0)  •  Esc to revert" } ?? "Return to confirm  •  Esc to cancel"
		show(message + "\n" + instruction)
		isConfirmation = true
		confirmationTitle = title
		confirmation = action
		cancelConfirmation = cancel
	}

	@discardableResult
	func submitConfirmation() -> Bool {
		guard let action = confirmation else { return false }
		cancelConfirmation = nil
		show(nil)
		action()
		return true
	}

	func requestExit(for instances: [AppInstance], force: Bool) {
		show(nil)
		isTrackingExit = true
		var accepted: [(identity: AppInstance, name: String)] = []
		var lines: [String] = []
		for instance in instances {
			guard let app = instance.resolve() else {
				lines.append("PID \(instance.pid): Already exited")
				continue
			}
			let name = "\(app.localizedName ?? "App") (\(instance.pid))"
			if force ? app.forceTerminate() : app.terminate() {
				accepted.append((instance, name))
			} else {
				lines.append("\(name): Quit request declined")
			}
		}
		let status = lines
		message = (status + accepted.map { "\($0.name): Quit request accepted" }).joined(separator: "\n")
		guard !accepted.isEmpty else {
			isTrackingExit = false
			return
		}
		let owner = revision
		Task { [weak self] in
			var previousStatus: [String] = []
			while !Task.isCancelled {
				try? await Task.sleep(for: .milliseconds(300))
				guard let self, self.revision == owner else { return }
				let currentStatus = accepted.map { target in
					target.identity.resolve() == nil ? "\(target.name): Exited" : "\(target.name): Quit request accepted"
				}
				if previousStatus != currentStatus {
					self.message = (status + currentStatus).joined(separator: "\n")
					previousStatus = currentStatus
				}
				if accepted.allSatisfy({ $0.identity.resolve() == nil }) {
					self.isTrackingExit = false
					return
				}
			}
		}
	}
}
