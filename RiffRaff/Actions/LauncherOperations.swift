import Foundation

/// Coordinates cancellable launcher work while retaining the existing drawer.
final class LauncherOperations {
	private let feedback: LauncherFeedback
	private let drawer: CommandRunnerService
	private var pending: Task<Void, Never>?
	private var progressMessage: String?

	init(feedback: LauncherFeedback, drawer: CommandRunnerService) {
		self.feedback = feedback
		self.drawer = drawer
	}

	func run<Value: Sendable>(
		_ headline: String, work: @escaping () async throws -> Value, complete: @escaping (Value, UUID?) -> Void
	) {
		cancel()
		let owner = drawer.drawerOwner
		let progress = headline + "  •  Esc to cancel"
		progressMessage = progress
		feedback.showProgress(progress) { [weak self] in self?.cancel() }
		pending = Task { [weak self] in
			let result: Result<Value, Error>
			do {
				try Task.checkCancellation()
				result = .success(try await work())
			} catch {
				result = .failure(error)
			}
			guard !Task.isCancelled, let self else { return }
			self.pending = nil
			self.progressMessage = nil
			guard self.feedback.message == progress else { return }
			self.feedback.show(nil)
			switch result {
			case .success(let value): complete(value, owner)
			case .failure(let error): self.feedback.show(error.localizedDescription)
			}
		}
	}

	func preview(
		title: String, body: String, headers: String? = nil, directory: URL? = nil,
		verbatim: Bool = false, owner: UUID?, copyOutput: (() -> Void)? = nil
	) {
		guard drawer.drawerOwner == owner, !drawer.isRunning else { return }
		drawer.showPreview(title: title, workingDirectory: directory, output: body, headers: headers,
			verbatim: verbatim, copyOutput: copyOutput)
	}

	func cancel() {
		pending?.cancel()
		pending = nil
		let progress = progressMessage
		progressMessage = nil
		if let progress, feedback.message == progress { feedback.show(nil) }
	}
}
