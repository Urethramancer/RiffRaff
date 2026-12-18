import AppKit
import Foundation
import Observation

/// Executes directory build/run commands and streams output to an in-app drawer or Terminal.
@Observable
final class CommandRunnerService {
	enum PreviewTab: String, CaseIterable {
		case body = "Body"
		case headers = "Headers"
	}

	private(set) var isDrawerVisible: Bool = false
	private(set) var isRunning: Bool = false
	private(set) var activeCommand: String = ""
	private(set) var workingDirectory: URL?
	private(set) var outputText: String = ""
	private(set) var exitCode: Int32?
	private(set) var duration: TimeInterval?
	private(set) var previewHeaders: String?
	var previewTab: PreviewTab = .body
	var visibleOutput: String { previewTab == .headers ? (previewHeaders ?? outputText) : outputText }

	private var currentProcess: Process?
	private(set) var drawerOwner: UUID?
	private var copyPreviewOutput: (() -> Void)?
	private var stopWorkflow: (() -> Void)?
	private(set) var canRerun = false
	private let maxOutputCharacters = 200_000
	private let processTracker: LaunchedProcessTracker?
	private let configStore: ConfigStore?

	private let usageTracker: UsageTracker?

	init(processTracker: LaunchedProcessTracker? = nil, configStore: ConfigStore? = nil, usageTracker: UsageTracker? = nil) {
		self.usageTracker = usageTracker
		self.processTracker = processTracker
		self.configStore = configStore
	}

	/// Returns directory commands matching `directoryURL` (marker matches first, universal rules after).
	func matchingCommands(
		for directoryURL: URL,
		rules: [DirectoryCommandRule],
		fileManager: FileManager = .default
	) -> [DirectoryCommandRule] {
		matchingCommandEvidence(for: directoryURL, rules: rules, fileManager: fileManager).map { $0.0 }
	}

	func matchingCommandEvidence(
		for directoryURL: URL, rules: [DirectoryCommandRule], fileManager: FileManager = .default
	) -> [(DirectoryCommandRule, [String])] {
		let matches = rules.compactMap { rule in
			rule.matchEvidence(at: directoryURL, fileManager: fileManager).map { (rule, $0) }
		}
		return matches.filter { $0.0.hasFilters } + matches.filter { !$0.0.hasFilters }
	}

	func run(command: String, in directoryURL: URL, runInTerminal: Bool) {
		if runInTerminal {
			openInTerminal(directoryURL: directoryURL, command: command)
			return
		}

		cancel()
		stopWorkflow = nil
		copyPreviewOutput = nil
		setPreviewHeaders(nil)

		isDrawerVisible = true
		isRunning = true
		activeCommand = command
		workingDirectory = directoryURL
		outputText = ""
		exitCode = nil
		duration = nil
		let startedAt = Date()
		canRerun = true
		let paths = configStore?.config.resolvedCommandPathDirectories()
		let process = Self.shellProcess(command: command, directory: directoryURL, paths: paths)

		let pipe = Pipe()
		process.standardOutput = pipe
		process.standardError = pipe
		let commandID = UUID()
		currentProcess = process
		drawerOwner = commandID

		final class PipeState: @unchecked Sendable {
			var isClosed = false
		}
		let readHandle = pipe.fileHandleForReading
		let pipeQueue = DispatchQueue(label: "net.grimdork.RiffRaff.command-pipe.\(commandID.uuidString)", qos: .userInitiated)
		let pipeState = PipeState()

		readHandle.readabilityHandler = { [weak self] handle in
			pipeQueue.sync {
				guard !pipeState.isClosed else {
					handle.readabilityHandler = nil
					return
				}
				let data = handle.availableData
				guard !data.isEmpty else {
					handle.readabilityHandler = nil
					return
				}
				let chunk = String(decoding: data, as: UTF8.self)
				DispatchQueue.main.async { [weak self] in
					MainActor.assumeIsolated {
						if self?.drawerOwner == commandID { self?.appendOutput(chunk) }
					}
				}
			}
		}

		process.terminationHandler = { [weak self] finished in
			let tail: String = pipeQueue.sync {
				readHandle.readabilityHandler = nil
				guard !pipeState.isClosed else { return "" }
				pipeState.isClosed = true
				let remaining = readHandle.readDataToEndOfFile()
				try? readHandle.close()
				return remaining.isEmpty ? "" : String(decoding: remaining, as: UTF8.self)
			}
			let code = finished.terminationReason == .uncaughtSignal ? 128 + finished.terminationStatus : finished.terminationStatus
			DispatchQueue.main.async { [weak self] in
				MainActor.assumeIsolated {
					guard let self else { return }
					self.processTracker?.unregisterCommand(id: commandID)
					guard self.drawerOwner == commandID else { return }
					if !tail.isEmpty {
						self.appendOutput(tail)
					}
					self.isRunning = false
					self.exitCode = code
					self.duration = Date().timeIntervalSince(startedAt)
					self.currentProcess = nil
				}
			}
		}

		do {
			try process.run()
			recordShellUse(command: command, directory: directoryURL, paths: paths)
			processTracker?.registerRunningCommand(
				id: commandID,
				command: command,
				workingDirectory: directoryURL,
				process: process,
				stop: { Self.stopProcessGroup(process) }
			)
		} catch {
			pipeQueue.sync {
				readHandle.readabilityHandler = nil
				pipeState.isClosed = true
				try? readHandle.close()
			}
			try? pipe.fileHandleForWriting.close()
			isRunning = false
			exitCode = -1
			outputText = "Failed to launch command: \(error.localizedDescription)\n"
			currentProcess = nil
		}
	}

	func showPreview(
		title: String, workingDirectory: URL?, output: String, headers: String? = nil,
		verbatim: Bool = false, copyOutput: (() -> Void)? = nil
	) {
		copyPreviewOutput = copyOutput
		setPreviewHeaders(headers)
		drawerOwner = UUID()
		stopWorkflow = nil
		currentProcess = nil
		isDrawerVisible = true
		isRunning = false
		canRerun = false
		activeCommand = title
		self.workingDirectory = workingDirectory
		outputText = verbatim ? output : Self.sanitizeTerminalOutput(output)
		exitCode = nil
		duration = nil
	}

	func beginWorkflow(title: String, directory: URL, stop: @escaping () -> Void) -> UUID {
		cancel()
		copyPreviewOutput = nil
		setPreviewHeaders(nil)
		currentProcess = nil
		let owner = UUID()
		drawerOwner = owner
		stopWorkflow = stop
		isDrawerVisible = true
		isRunning = true
		canRerun = false
		activeCommand = title
		workingDirectory = directory
		outputText = ""
		exitCode = nil
		duration = nil
		return owner
	}

	func updateWorkflow(owner: UUID, output: String, finished: Bool = false, exitCode: Int32? = nil, duration: TimeInterval? = nil) {
		guard drawerOwner == owner else { return }
		outputText = Self.sanitizeTerminalOutput(String(output.suffix(maxOutputCharacters)))
		if finished {
			isRunning = false
			self.exitCode = exitCode
			self.duration = duration
			stopWorkflow = nil
		}
	}

	func rerun() {
		guard canRerun, let workingDirectory else { return }
		run(command: activeCommand, in: workingDirectory, runInTerminal: false)
	}

	func cancel() {
		if let stopWorkflow {
			stopWorkflow()
			return
		}
		if let process = currentProcess, process.isRunning {
			Self.stopProcessGroup(process)
		}
	}

	func copyOutput() {
		if let copyPreviewOutput {
			copyPreviewOutput()
		} else {
			NSPasteboard.general.clearContents()
			NSPasteboard.general.setString(visibleOutput, forType: .string)
		}
	}

	func closeDrawer() {
		cancel()
		drawerOwner = nil
		copyPreviewOutput = nil
		setPreviewHeaders(nil)
		stopWorkflow = nil
		currentProcess = nil
		isDrawerVisible = false
		isRunning = false
	}

	private func setPreviewHeaders(_ headers: String?) {
		previewHeaders = headers.map(Self.sanitizeTerminalOutput)
		previewTab = .body
	}

	nonisolated static func resolvedTerminalBundleID(configured: String?) -> String {
		guard let trimmed = configured?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
			return ConfigStore.defaultTerminalBundleID
		}
		return trimmed
	}

	nonisolated static func launchArguments(forTerminalBundleID bundleID: String, scriptURL: URL, directoryURL: URL) -> [String]? {
		switch bundleID {
		case "com.mitchellh.ghostty":
			return ["-e", scriptURL.path]
		case "org.alacritty":
			return ["--working-directory", directoryURL.path, "-e", scriptURL.path]
		case "net.kovidgoyal.kitty":
			return ["--directory", directoryURL.path, scriptURL.path]
		case "com.github.wez.wezterm":
			return ["start", "--cwd", directoryURL.path, "--", scriptURL.path]
		default:
			return nil
		}
	}

	func openInTerminal(
		directoryURL: URL, command: String? = nil, paths: [String]? = nil,
		completion: ((Error?) -> Void)? = nil
	) {
		let preferredBundleID = Self.resolvedTerminalBundleID(configured: configStore?.config.terminalBundleID)
		let resolvedBundleID: String
		let terminalURL: URL
		if let preferredURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: preferredBundleID) {
			resolvedBundleID = preferredBundleID
			terminalURL = preferredURL
		} else if preferredBundleID != ConfigStore.defaultTerminalBundleID,
				  let fallbackURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: ConfigStore.defaultTerminalBundleID) {
			NSLog("RiffRaff: configured terminal %@ is unavailable, falling back to Terminal.app", preferredBundleID)
			resolvedBundleID = ConfigStore.defaultTerminalBundleID
			terminalURL = fallbackURL
		} else {
			NSLog("RiffRaff: Terminal is unavailable")
			completion?(CocoaError(.fileNoSuchFile))
			return
		}

		let shellPaths = paths ?? configStore?.config.resolvedCommandPathDirectories()
		let scriptURL: URL?
		if let command, !command.isEmpty {
			do {
				let script = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
					appropriateFor: FileManager.default.temporaryDirectory, create: true)
					.appendingPathComponent("Riff-Raff.command")
				let scriptContent = """
				#!/bin/zsh
				/bin/rm -f -- "$0"
				/bin/rmdir -- "${0:h}"
				\(Self.pathExport(shellPaths))cd \(Self.shellQuote(directoryURL.path)) || exit 1
				\(command)
				"""
				do {
					try scriptContent.write(to: script, atomically: true, encoding: .utf8)
					try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
				} catch {
					try? FileManager.default.removeItem(at: script.deletingLastPathComponent())
					throw error
				}
				scriptURL = script
			} catch {
				completion?(error)
				return
			}
		} else {
			scriptURL = nil
		}

		let config = NSWorkspace.OpenConfiguration()
		config.activates = true
		let previouslyRunning = LaunchedProcessTracker.runningAppPIDs()
		let handleLaunch: (NSRunningApplication?, Error?) -> Void = { app, error in
			Task { @MainActor in
				if error == nil {
					self.processTracker?.recordLaunch(app, excluding: previouslyRunning)
					if let command {
						self.recordShellUse(command: command, directory: directoryURL, paths: shellPaths)
					}
				} else {
					NSLog("RiffRaff: macOS rejected the Terminal hand-off")
					if let scriptURL { try? FileManager.default.removeItem(at: scriptURL.deletingLastPathComponent()) }
				}
				completion?(error)
			}
		}

		if let scriptURL,
		   let args = Self.launchArguments(forTerminalBundleID: resolvedBundleID, scriptURL: scriptURL, directoryURL: directoryURL) {
			config.arguments = args
			config.createsNewApplicationInstance = true
			NSWorkspace.shared.openApplication(at: terminalURL, configuration: config, completionHandler: handleLaunch)
		} else {
			NSWorkspace.shared.open([scriptURL ?? directoryURL], withApplicationAt: terminalURL, configuration: config, completionHandler: handleLaunch)
		}
	}

	func recordShellUse(command: String, directory: URL, paths: [String]?) {
		guard let paths, let name = ShellCommandService.executableName(command: command, paths: paths, workingDirectory: directory) else { return }
		usageTracker?.recordUse(for: "shell:\(name)")
	}

	nonisolated static func shellProcess(command: String, directory: URL, paths: [String]?) -> Process {
		let process = Process()
		process.executableURL = URL(fileURLWithPath: "/bin/zsh")
		process.arguments = ["-l", "-c", pathExport(paths) + command]
		process.currentDirectoryURL = directory
		process.standardInput = FileHandle.nullDevice
		return process
	}

	nonisolated static func stopProcessGroup(_ process: Process, signal: Int32 = SIGTERM) {
		guard process.isRunning else { return }
		let pid = process.processIdentifier
		// Process starts the child in its own process group on macOS.
		if pid > 0, getpgid(pid) == pid {
			kill(-pid, signal)
		} else if pid > 0 {
			kill(pid, signal)
		}
	}

	nonisolated static func shellQuote(_ value: String) -> String {
		"'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
	}

	private nonisolated static func pathExport(_ paths: [String]?) -> String {
		guard let paths else { return "" }
		return "export PATH=\(shellQuote(paths.joined(separator: ":")))\n"
	}

	/// Strips ANSI escape sequences and normalises carriage returns for clean drawer display.
	nonisolated static func sanitizeTerminalOutput(_ text: String) -> String {
		// Remove ANSI CSI sequences (\e[...X) and OSC sequences (\e]...\a or \e]...\e\\)
		let ansiPattern = #"\x1B(?:\[[0-9;?]*[ -/]*[@-~]|\][^\x07\x1B]*(?:\x07|\x1B\\)|[@-Z\\-_])"#
		var cleaned = text.replacingOccurrences(of: ansiPattern, with: "", options: .regularExpression)
		cleaned = cleaned.replacingOccurrences(of: "\r\n", with: "\n")
		cleaned = cleaned.replacingOccurrences(of: "\r", with: "\n")
		return cleaned
	}

	private func appendOutput(_ chunk: String) {
		outputText.append(Self.sanitizeTerminalOutput(chunk))
		if outputText.count > maxOutputCharacters {
			let overflow = outputText.count - maxOutputCharacters
			outputText.removeFirst(overflow)
		}
	}
}
