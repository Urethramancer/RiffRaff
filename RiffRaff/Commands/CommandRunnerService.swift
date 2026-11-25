import AppKit
import Foundation
import Observation

/// Executes directory build/run commands and streams output to an in-app drawer or Terminal.
@Observable
final class CommandRunnerService {
	private(set) var isDrawerVisible: Bool = false
	private(set) var isRunning: Bool = false
	private(set) var activeCommand: String = ""
	private(set) var workingDirectory: URL?
	private(set) var outputText: String = ""
	private(set) var exitCode: Int32?
	private(set) var duration: TimeInterval?

	private var currentProcess: Process?
	private var currentCommandID: UUID?
	private var currentPipe: Pipe?
	private var startTime: Date?
	private let maxOutputCharacters = 200_000
	private let processTracker: LaunchedProcessTracker?
	private let configStore: ConfigStore?

	init(processTracker: LaunchedProcessTracker? = nil, configStore: ConfigStore? = nil) {
		self.processTracker = processTracker
		self.configStore = configStore
	}

	/// Returns directory commands matching `directoryURL` (marker matches first, universal rules after).
	func matchingCommands(
		for directoryURL: URL,
		rules: [DirectoryCommandRule],
		fileManager: FileManager = .default
	) -> [DirectoryCommandRule] {
		let specific = rules.filter { !$0.markerFiles.isEmpty && $0.matchesDirectory(at: directoryURL, fileManager: fileManager) }
		let universal = rules.filter { $0.markerFiles.isEmpty }
		return specific + universal
	}

	func run(command: String, in directoryURL: URL, runInTerminal: Bool) {
		if runInTerminal {
			openInTerminal(directoryURL: directoryURL, command: command)
			return
		}

		cancel()

		isDrawerVisible = true
		isRunning = true
		activeCommand = command
		workingDirectory = directoryURL
		outputText = ""
		exitCode = nil
		duration = nil
		startTime = Date()

		let process = Process()
		process.executableURL = URL(fileURLWithPath: "/bin/zsh")
		if let customPath = configStore?.config.customCommandPathString() {
			var env = ProcessInfo.processInfo.environment
			env["PATH"] = customPath
			process.environment = env
			let escapedPath = customPath.replacingOccurrences(of: "'", with: "'\\''")
			process.arguments = ["-l", "-c", "export PATH='\(escapedPath)'; \(command)"]
		} else {
			process.arguments = ["-l", "-c", command]
		}
		process.currentDirectoryURL = directoryURL

		let pipe = Pipe()
		process.standardInput = FileHandle.nullDevice
		process.standardOutput = pipe
		process.standardError = pipe
		let commandID = UUID()
		currentProcess = process
		currentCommandID = commandID
		currentPipe = pipe

		let readHandle = pipe.fileHandleForReading
		readHandle.readabilityHandler = { [weak self] handle in
			let data = handle.availableData
			guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
				return
			}
			Task { @MainActor [weak self] in
				self?.appendOutput(chunk)
			}
		}

		process.terminationHandler = { [weak self] finished in
			readHandle.readabilityHandler = nil
			let remaining = readHandle.readDataToEndOfFile()
			let tail = (!remaining.isEmpty ? (String(data: remaining, encoding: .utf8) ?? "") : "")
			let code = finished.terminationStatus
			Task { @MainActor [weak self] in
				guard let self else { return }
				if !tail.isEmpty {
					self.appendOutput(tail)
				}
				self.isRunning = false
				self.exitCode = code
				if let start = self.startTime {
					self.duration = Date().timeIntervalSince(start)
				}
				self.processTracker?.unregisterCommand(id: commandID)
				self.currentProcess = nil
				self.currentCommandID = nil
				self.currentPipe = nil
			}
		}

		do {
			try process.run()
			processTracker?.registerRunningCommand(
				id: commandID,
				command: command,
				workingDirectory: directoryURL,
				process: process
			)
		} catch {
			readHandle.readabilityHandler = nil
			isRunning = false
			exitCode = -1
			outputText = "Failed to launch command: \(error.localizedDescription)\n"
			currentProcess = nil
			currentCommandID = nil
			currentPipe = nil
		}
	}

	func showCustomOutput(title: String, workingDirectory: URL?, output: String, exitCode: Int32, duration: TimeInterval) {
		isDrawerVisible = true
		isRunning = false
		activeCommand = title
		self.workingDirectory = workingDirectory
		outputText = Self.sanitizeTerminalOutput(output)
		self.exitCode = exitCode
		self.duration = duration
	}

	func rerun() {
		guard !activeCommand.isEmpty, let workingDirectory else { return }
		run(command: activeCommand, in: workingDirectory, runInTerminal: false)
	}

	func cancel() {
		currentPipe?.fileHandleForReading.readabilityHandler = nil
		if let process = currentProcess, process.isRunning {
			process.terminate()
		}
		currentProcess = nil
		currentPipe = nil
		isRunning = false
	}

	func closeDrawer() {
		cancel()
		isDrawerVisible = false
	}

	func openInTerminal(directoryURL: URL, command: String? = nil) {
		guard let terminalURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
			return
		}

		if let command, !command.isEmpty {
			let escapedDir = directoryURL.path.replacingOccurrences(of: "'", with: "'\\''")
			let pathExport: String
			if let customPath = configStore?.config.customCommandPathString() {
				let escapedPath = customPath.replacingOccurrences(of: "'", with: "'\\''")
				pathExport = "export PATH='\(escapedPath)'\n"
			} else {
				pathExport = ""
			}
			let scriptContent = """
			#!/bin/zsh
			\(pathExport)cd '\(escapedDir)' || exit 1
			\(command)
			"""
			let scriptURL = FileManager.default.temporaryDirectory
				.appendingPathComponent("riffraff-\(UUID().uuidString).command")
			do {
				try scriptContent.write(to: scriptURL, atomically: true, encoding: .utf8)
				try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
				let config = NSWorkspace.OpenConfiguration()
				config.activates = true
				NSWorkspace.shared.open([scriptURL], withApplicationAt: terminalURL, configuration: config)
				return
			} catch {
				NSLog("RiffRaff: failed to create .command script: %@", error.localizedDescription)
			}
		}

		let config = NSWorkspace.OpenConfiguration()
		config.activates = true
		NSWorkspace.shared.open([directoryURL], withApplicationAt: terminalURL, configuration: config)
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
