import Foundation

final class DeveloperToolController {
	private let feedback: LauncherFeedback
	private let operations: LauncherOperations
	private let runner: CommandRunnerService
	private let history: UsageTracker
	private let config: ConfigStore
	private let router: QueryRouter
	private let dismiss: () -> Void

	init(feedback: LauncherFeedback, operations: LauncherOperations, runner: CommandRunnerService,
		 history: UsageTracker, config: ConfigStore, router: QueryRouter, dismiss: @escaping () -> Void) {
		self.feedback = feedback
		self.operations = operations
		self.runner = runner
		self.history = history
		self.config = config
		self.router = router
		self.dismiss = dismiss
	}

	func perform(_ action: DeveloperAction) {
		switch action {
		case .git(let view, let target):
			operations.run("Inspecting the Git worktree…", work: { try await GitWorktree.inspect(view, target: target) }) { [weak self] preview, owner in
				self?.operations.preview(title: view.title, body: preview.text, directory: preview.root, owner: owner)
			}
		case .gitTerminal(let target):
			operations.run("Finding the Git worktree…", work: { try await GitWorktree.root(for: target) }) { [weak self] root, _ in
				self?.openTerminal(in: root)
			}
		case .ssh(let destination):
			operations.cancel()
			openTerminal(in: config.config.resolvedShellWorkingDirectory(), destination: destination)
		case .manual(let page):
			operations.run("Loading the local manual page…", work: { try await page.load() }) { [weak self] text, owner in
				self?.operations.preview(title: page.label, body: text, owner: owner)
			}
		}
	}

	private func openTerminal(in directory: URL, destination: SSHDestination? = nil) {
		let query = router.query
		runner.openInTerminal(directoryURL: directory, command: destination?.terminalCommand) {
			[weak self] error in
			guard let self else { return }
			if error != nil {
				if self.router.query == query { self.feedback.show("Riff-Raff couldn’t open Terminal.") }
			} else {
				if let destination { self.history.recordUse(for: destination.historyKey) }
				if self.router.query == query { self.dismiss() }
			}
		}
	}
}
