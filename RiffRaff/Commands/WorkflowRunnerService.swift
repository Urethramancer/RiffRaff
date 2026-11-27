import AppKit
import Foundation

/// Previews and executes sequential workflow steps using the same resolution rules.
final class WorkflowRunnerService {
	private let alternativeApps: AlternativeAppsService
	private let commandRunner: CommandRunnerService
	private let configStore: ConfigStore?
	private let usageTracker: UsageTracker?
	private let processTracker: LaunchedProcessTracker?

	private final class Run {
		var cancelled = false
		var shell: ManagedWorkflowShell?

		func stop() {
			cancelled = true
			shell?.stop(.cancelled)
		}
	}

	private nonisolated struct Context {
		let target: URL?
		let base: URL
		let query: String

		init(target: URL?, query: String) {
			self.target = target
			self.query = query
			if let target {
				var isDirectory: ObjCBool = false
				let exists = FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory)
				base = exists && isDirectory.boolValue ? target : target.deletingLastPathComponent()
			} else {
				base = FileManager.default.homeDirectoryForCurrentUser
			}
		}

		func expand(_ template: String, previous: String) -> String {
			WorkflowRunnerService.substitutePlaceholders(template, targetURL: target, directoryURL: base,
				queryArgument: query, previousOutput: previous)
		}

		func path(_ value: String) -> URL {
			let expanded = (value as NSString).expandingTildeInPath
			return URL(fileURLWithPath: expanded, relativeTo: base).standardizedFileURL
		}

		func shellDirectory(for step: WorkflowStep, previous: String) -> URL {
			guard let override = step.workingDirectory, !override.isEmpty else { return base }
			return path(expand(override, previous: previous))
		}
	}

	init(
		alternativeApps: AlternativeAppsService,
		commandRunner: CommandRunnerService,
		configStore: ConfigStore? = nil,
		usageTracker: UsageTracker? = nil,
		processTracker: LaunchedProcessTracker? = nil
	) {
		self.alternativeApps = alternativeApps
		self.commandRunner = commandRunner
		self.configStore = configStore
		self.usageTracker = usageTracker
		self.processTracker = processTracker
	}

	func preview(workflow: WorkflowRule, targetURL: URL? = nil, queryArgument: String = "") {
		let context = Context(target: targetURL, query: queryArgument)
		commandRunner.showPreview(title: "Preview Workflow · \(workflow.name)", workingDirectory: context.base,
			output: Self.previewText(workflow: workflow, context: context))
	}

	nonisolated static func previewText(workflow: WorkflowRule, targetURL: URL? = nil, queryArgument: String = "") -> String {
		previewText(workflow: workflow, context: Context(target: targetURL, query: queryArgument))
	}

	private nonisolated static func previewText(workflow: WorkflowRule, context: Context) -> String {
		var previous = ""
		return workflow.steps.enumerated().map { index, step in
			var value = context.expand(step.value, previous: previous)
			if step.kind == .revealInFinder {
				value = value.isEmpty ? (context.target ?? context.base).path : context.path(value).path
			} else if step.kind == .openURL, !value.contains("://"), !value.isEmpty {
				value = "https://" + value
			} else if step.kind == .launchApp, value.contains("/") {
				value = context.path(value).path
			}
			var lines = ["\(index + 1). \(step.kind.displayName)", "   \(value)"]
			if step.kind == .shellCommand {
				lines.append("   Working directory: \(context.shellDirectory(for: step, previous: previous).path)")
				if step.runInTerminal {
					lines.append("   Terminal · advance on hand-off acceptance")
				} else {
					lines.append("   In-app output · \(step.timeoutSeconds.map { "\($0)s timeout" } ?? "no timeout")")
					previous = "[pending output from step \(index + 1)]"
				}
			}
			lines.append(step.continueOnError == true ? "   On failure: continue" : "   On failure: stop")
			return lines.joined(separator: "\n")
		}.joined(separator: "\n\n")
	}

	func run(workflow: WorkflowRule, targetURL: URL? = nil, queryArgument: String = "") {
		let context = Context(target: targetURL, query: queryArgument)
		let paths = configStore?.config.resolvedCommandPathDirectories()
		let run = Run()
		let owner = commandRunner.beginWorkflow(title: "Workflow · \(workflow.name)", directory: context.base, stop: run.stop)
		usageTracker?.recordUse(for: "workflow:\(workflow.id)")
		Task {
			let startedAt = Date()
			var previous = ""
			var output = ""
			var status: Int32 = 0
			for (index, step) in workflow.steps.enumerated() {
				guard !run.cancelled else { break }
				let label = "Step \(index + 1) · \(step.kind.displayName)"
				commandRunner.updateWorkflow(owner: owner, output: output + "\(label)…\n")
				do {
					let result = try await execute(step, context: context, previous: previous, paths: paths, run: run)
					if let result {
						previous = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
						if !result.output.isEmpty {
							output += result.output
							if !output.hasSuffix("\n") { output += "\n" }
						}
						if result.exitCode != 0 {
							throw StepError.shellFailure(result.exitCode, result.stopReason)
						}
					}
					output += "\(label): Completed\n"
				} catch {
					let failure = error as? StepError
					if status == 0 { status = failure?.exitCode ?? 1 }
					output += "\(label): \(error.localizedDescription)\n"
					if step.continueOnError != true { break }
				}
			}
			if run.cancelled {
				if status == 0 { status = 130 }
				output += "Workflow stopped.\n"
			} else {
				output += status == 0 ? "Workflow completed.\n" : "Workflow failed.\n"
			}
			commandRunner.updateWorkflow(owner: owner, output: output, finished: true, exitCode: status,
				duration: Date().timeIntervalSince(startedAt))
		}
	}

	private func execute(
		_ step: WorkflowStep, context: Context, previous: String, paths: [String]?, run: Run
	) async throws -> ManagedWorkflowShell.Result? {
		let value = context.expand(step.value, previous: previous)
		switch step.kind {
		case .shellCommand:
			let directory = context.shellDirectory(for: step, previous: previous)
			var isDirectory: ObjCBool = false
			guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory),
				  isDirectory.boolValue else { throw StepError.invalidDirectory(directory) }
			if let timeout = step.timeoutSeconds,
			   !timeout.isFinite || timeout <= 0 || timeout >= Double(Int64.max / 1_000_000_000) {
				throw StepError.invalidTimeout
			}
			guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw StepError.emptyCommand }
			if step.runInTerminal {
				try await accept { completion in
					commandRunner.openInTerminal(directoryURL: directory, command: value, paths: paths, completion: completion)
				}
			} else {
				let job = try ManagedWorkflowShell(command: value, directory: directory, paths: paths, timeoutSeconds: step.timeoutSeconds)
				let id = UUID()
				run.shell = job
				processTracker?.registerRunningCommand(id: id, command: value, workingDirectory: directory, process: job.process, stop: run.stop)
				commandRunner.recordShellUse(command: value, directory: directory, paths: paths)
				let result = await Task.detached(priority: .userInitiated) { job.waitForResult() }.value
				processTracker?.unregisterCommand(id: id)
				run.shell = nil
				return result
			}
		case .openURL:
			try await accept { completion in
				alternativeApps.openURLString(value, browserBundleID: nil, completion: completion)
			}
		case .launchApp:
			let candidate = context.path(value)
			let workspace = NSWorkspace.shared
			let app = FileManager.default.fileExists(atPath: candidate.path) && candidate.pathExtension.lowercased() == "app"
				? candidate : workspace.urlForApplication(withBundleIdentifier: value) ?? Self.findApplicationURL(named: value)
			guard let app else { throw StepError.applicationMissing }
			try await accept { completion in alternativeApps.open(app, completion: completion) }
		case .copyToClipboard:
			guard alternativeApps.copyString(value) else { throw StepError.pasteboardFailure }
		case .revealInFinder:
			let url = value.isEmpty ? context.target ?? context.base : context.path(value)
			guard FileManager.default.fileExists(atPath: url.path) else { throw StepError.targetMissing }
			alternativeApps.revealInFinder(url)
		}
		return nil
	}

	private func accept(_ handOff: (@escaping (Error?) -> Void) -> Void) async throws {
		try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
			handOff { error in
				if let error {
					continuation.resume(throwing: StepError.handOffFailed(error))
				} else {
					continuation.resume()
				}
			}
		}
	}

	private enum StepError: LocalizedError {
		case invalidDirectory(URL), invalidTimeout, emptyCommand, targetMissing, applicationMissing, pasteboardFailure
		case handOffFailed(Error), shellFailure(Int32, ManagedWorkflowShell.StopReason?)

		var exitCode: Int32 {
			if case .shellFailure(let code, _) = self { return code }
			return 1
		}

		var errorDescription: String? {
			switch self {
			case .invalidDirectory(let url): "Invalid working directory: \(url.path)"
			case .invalidTimeout: "The timeout must be a positive, finite number of seconds within the supported range."
			case .emptyCommand: "Enter a shell command."
			case .applicationMissing: "Application could not be found."
			case .targetMissing: "Finder target could not be found."
			case .pasteboardFailure: "The pasteboard rejected the text."
			case .handOffFailed(let error): "macOS rejected the hand-off. \(error.localizedDescription)"
			case .shellFailure(_, .timedOut): "Shell command timed out."
			case .shellFailure(_, .cancelled): "Shell command stopped."
			case .shellFailure(let code, nil): "Shell command failed (exit \(code))."
			}
		}
	}

	private static func findApplicationURL(named name: String) -> URL? {
		let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty, !trimmed.contains("/") else { return nil }
		let bundleName = trimmed.hasSuffix(".app") ? trimmed : "\(trimmed).app"
		for directory in ["/Applications", "/System/Applications", "/System/Applications/Utilities", "~/Applications"] {
			let expanded = (directory as NSString).expandingTildeInPath
			let candidate = URL(fileURLWithPath: expanded).appendingPathComponent(bundleName)
			if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
		}
		return nil
	}

	nonisolated static func substitutePlaceholders(
		_ template: String, targetURL: URL?, directoryURL: URL, queryArgument: String, previousOutput: String
	) -> String {
		let values = [
			"{path}": targetURL?.path ?? directoryURL.path,
			"{dir}": directoryURL.path,
			"{name}": targetURL?.lastPathComponent ?? directoryURL.lastPathComponent,
			"{query}": queryArgument,
			"{prev}": previousOutput
		]
		// Expand the original template in one pass so substituted values are literal.
		var result = ""
		var start = template.startIndex
		while let range = template.range(of: #"\{(?:path|dir|name|query|prev)\}"#,
			options: .regularExpression, range: start..<template.endIndex) {
			result += template[start..<range.lowerBound]
			result += values[String(template[range]), default: ""]
			start = range.upperBound
		}
		result += template[start...]
		return result
	}

	nonisolated static func executeShellStep(
		command: String, workingDirectory: URL, customPath: String? = nil, timeoutSeconds: Double? = nil
	) -> (output: String, exitCode: Int32) {
		do {
			let job = try ManagedWorkflowShell(command: command, directory: workingDirectory,
				paths: customPath?.components(separatedBy: ":"), timeoutSeconds: timeoutSeconds)
			let result = job.waitForResult()
			return (result.output, result.exitCode)
		} catch {
			return ("Failed to run step: \(error.localizedDescription)\n", -1)
		}
	}
}
