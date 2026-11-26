import AppKit
import Foundation

/// Executes multi-step `WorkflowRule` pipelines sequentially off the main thread.
final class WorkflowRunnerService {
	private let alternativeApps: AlternativeAppsService
	private let commandRunner: CommandRunnerService
	private let configStore: ConfigStore?

	init(
		alternativeApps: AlternativeAppsService,
		commandRunner: CommandRunnerService,
		configStore: ConfigStore? = nil
	) {
		self.alternativeApps = alternativeApps
		self.commandRunner = commandRunner
		self.configStore = configStore
	}

	func run(workflow: WorkflowRule, targetURL: URL? = nil, queryArgument: String = "") {
		let directoryURL: URL = {
			guard let targetURL else {
				return FileManager.default.homeDirectoryForCurrentUser
			}
			var isDir: ObjCBool = false
			if FileManager.default.fileExists(atPath: targetURL.path, isDirectory: &isDir), isDir.boolValue {
				return targetURL
			}
			return targetURL.deletingLastPathComponent()
		}()

		let customPath = configStore?.config.customCommandPathString()
		Task.detached(priority: .userInitiated) { [weak self] in
			guard let self else { return }
			let startedAt = Date()
			var previousOutput = ""
			var aggregatedOutput = ""
			var lastExitCode: Int32 = 0
			var ranInAppShell = false

			for step in workflow.steps {
				let expanded = Self.substitutePlaceholders(
					step.value,
					targetURL: targetURL,
					directoryURL: directoryURL,
					queryArgument: queryArgument,
					previousOutput: previousOutput
				)

				switch step.kind {
				case .shellCommand:
					if step.runInTerminal {
						await MainActor.run {
							self.commandRunner.openInTerminal(directoryURL: directoryURL, command: expanded)
						}
					} else {
						ranInAppShell = true
						let result = Self.executeShellStep(
							command: expanded,
							workingDirectory: directoryURL,
							customPath: customPath
						)
						previousOutput = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
						if !result.output.isEmpty {
							aggregatedOutput += result.output
							if !aggregatedOutput.hasSuffix("\n") {
								aggregatedOutput += "\n"
							}
						}
						lastExitCode = result.exitCode
						if result.exitCode != 0 {
							break
						}
					}

				case .openURL:
					await MainActor.run {
						self.alternativeApps.openURLString(expanded, browserBundleID: nil)
					}

				case .launchApp:
					await MainActor.run {
						let appURL = URL(fileURLWithPath: (expanded as NSString).expandingTildeInPath)
						if FileManager.default.fileExists(atPath: appURL.path) {
							self.alternativeApps.open(appURL)
						} else if let byBundleID = NSWorkspace.shared.urlForApplication(withBundleIdentifier: expanded) {
							self.alternativeApps.open(byBundleID)
						} else if let byName = Self.findApplicationURL(named: expanded) {
							self.alternativeApps.open(byName)
						}
					}

				case .copyToClipboard:
					await MainActor.run {
						self.alternativeApps.copyString(expanded)
					}

				case .revealInFinder:
					await MainActor.run {
						let path = expanded.isEmpty ? (targetURL?.path ?? directoryURL.path) : (expanded as NSString).expandingTildeInPath
						self.alternativeApps.revealInFinder(URL(fileURLWithPath: path))
					}
				}
			}

			if ranInAppShell {
				let elapsed = Date().timeIntervalSince(startedAt)
				let finalOutput = aggregatedOutput
				let finalExitCode = lastExitCode
				await MainActor.run {
					self.commandRunner.showCustomOutput(
						title: "Workflow: \(workflow.name)",
						workingDirectory: directoryURL,
						output: finalOutput,
						exitCode: finalExitCode,
						duration: elapsed
					)
				}
			}
		}
	}

	private static func findApplicationURL(named name: String, fileManager: FileManager = .default) -> URL? {
		let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return nil }
		let bundleName = trimmed.hasSuffix(".app") ? trimmed : "\(trimmed).app"
		let searchDirs = [
			"/Applications",
			"/System/Applications",
			"/System/Applications/Utilities",
			"~/Applications"
		]
		for dir in searchDirs {
			let expandedDir = NSString(string: dir).expandingTildeInPath
			let candidate = URL(fileURLWithPath: expandedDir).appendingPathComponent(bundleName)
			if fileManager.fileExists(atPath: candidate.path) {
				return candidate
			}
		}
		return nil
	}

	nonisolated static func substitutePlaceholders(
		_ template: String,
		targetURL: URL?,
		directoryURL: URL,
		queryArgument: String,
		previousOutput: String
	) -> String {
		let path = targetURL?.path ?? directoryURL.path
		let name = targetURL?.lastPathComponent ?? directoryURL.lastPathComponent
		return template
			.replacingOccurrences(of: "{path}", with: path)
			.replacingOccurrences(of: "{dir}", with: directoryURL.path)
			.replacingOccurrences(of: "{name}", with: name)
			.replacingOccurrences(of: "{query}", with: queryArgument)
			.replacingOccurrences(of: "{prev}", with: previousOutput)
	}

	nonisolated static func executeShellStep(
		command: String,
		workingDirectory: URL,
		customPath: String? = nil
	) -> (output: String, exitCode: Int32) {
		let process = Process()
		process.executableURL = URL(fileURLWithPath: "/bin/zsh")
		if let customPath, !customPath.isEmpty {
			var env = ProcessInfo.processInfo.environment
			env["PATH"] = customPath
			process.environment = env
			let escapedPath = customPath.replacingOccurrences(of: "'", with: "'\\''")
			process.arguments = ["-l", "-c", "export PATH='\(escapedPath)'; \(command)"]
		} else {
			process.arguments = ["-l", "-c", command]
		}
		process.currentDirectoryURL = workingDirectory

		let pipe = Pipe()
		process.standardInput = FileHandle.nullDevice
		process.standardOutput = pipe
		process.standardError = pipe

		do {
			try process.run()
			let data = pipe.fileHandleForReading.readDataToEndOfFile()
			process.waitUntilExit()
			let output = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) ?? ""
			return (output, process.terminationStatus)
		} catch {
			return ("Failed to run step: \(error.localizedDescription)\n", -1)
		}
	}
}
