import Foundation

/// Coordinates cancellable launcher work while retaining the existing drawer.
final class LauncherOperations {
	private let feedback: LauncherFeedback
	private let drawer: CommandRunnerService
	private var pending: Task<Void, Never>?
	private var operationID: UUID?

	init(feedback: LauncherFeedback, drawer: CommandRunnerService) {
		self.feedback = feedback
		self.drawer = drawer
	}

	deinit {
		pending?.cancel()
	}

	func run<Value: Sendable>(
		_ headline: String, work: @escaping () async throws -> Value, complete: @escaping (Value, UUID?) -> Void
	) {
		cancel()
		let id = UUID()
		operationID = id
		let owner = drawer.drawerOwner
		let progress = headline + "  •  Esc to cancel"
		feedback.showProgress(progress) { [weak self] in self?.cancel(id: id) }
		pending = Task { [weak self] in
			let result: Result<Value, Error>
			do {
				try Task.checkCancellation()
				result = .success(try await work())
			} catch {
				result = .failure(error)
			}
			guard !Task.isCancelled, let self, self.operationID == id else { return }
			self.pending = nil
			self.operationID = nil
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

	func cancel(id: UUID? = nil) {
		if let id, operationID != id { return }
		pending?.cancel()
		pending = nil
		let hadOperation = operationID != nil
		operationID = nil
		if hadOperation, feedback.hasActiveProgress { feedback.show(nil) }
	}
}
