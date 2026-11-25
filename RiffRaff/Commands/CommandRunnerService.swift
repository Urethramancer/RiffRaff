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
	private var currentPipe: Pipe?
	private var startTime: Date?
	private let maxOutputCharacters = 200_000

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
		process.arguments = ["-l", "-c", command]
		process.currentDirectoryURL = directoryURL

		let pipe = Pipe()
		process.standardOutput = pipe
		process.standardError = pipe
		currentProcess = process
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
				self.currentProcess = nil
				self.currentPipe = nil
			}
		}

		do {
			try process.run()
		} catch {
			readHandle.readabilityHandler = nil
			isRunning = false
			exitCode = -1
			outputText = "Failed to launch command: \(error.localizedDescription)\n"
			currentProcess = nil
			currentPipe = nil
		}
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
		if let command, !command.isEmpty {
			let escapedDir = escapeAppleScriptString(directoryURL.path)
			let escapedCmd = escapeAppleScriptString(command)
			let scriptSource = """
			tell application "Terminal"
				activate
				do script "cd '\(escapedDir.replacingOccurrences(of: "'", with: "'\\''"))' && \(escapedCmd)"
			end tell
			"""
			if let script = NSAppleScript(source: scriptSource) {
				var errorDict: NSDictionary?
				script.executeAndReturnError(&errorDict)
				if errorDict == nil {
					return
				}
			}
		}

		if let terminalURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
			let config = NSWorkspace.OpenConfiguration()
			config.activates = true
			NSWorkspace.shared.open([directoryURL], withApplicationAt: terminalURL, configuration: config)
		}
	}

	private func appendOutput(_ chunk: String) {
		outputText.append(chunk)
		if outputText.count > maxOutputCharacters {
			let overflow = outputText.count - maxOutputCharacters
			outputText.removeFirst(overflow)
		}
	}

	private func escapeAppleScriptString(_ value: String) -> String {
		value
			.replacingOccurrences(of: "\\", with: "\\\\")
			.replacingOccurrences(of: "\"", with: "\\\"")
	}
}
