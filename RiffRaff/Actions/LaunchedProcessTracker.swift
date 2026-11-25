import AppKit
import Foundation
import Observation

/// Metadata describing an active shell command started by Riff-Raff.
nonisolated struct LaunchedCommandInfo: Identifiable, Equatable, Sendable {
	let id: UUID
	let command: String
	let workingDirectory: URL
	let pid: Int32
	let startedAt: Date
}

/// Tracks apps and background processes launched through Riff-Raff.
@Observable
final class LaunchedProcessTracker {
	private(set) var launchedBundleIDs: Set<String> = []
	private(set) var launchedAppPaths: Set<String> = []
	private(set) var activeCommands: [LaunchedCommandInfo] = []

	private var processHandles: [UUID: Process] = [:]

	func recordAppLaunch(url: URL, bundleID: String? = nil) {
		launchedAppPaths.insert(url.standardizedFileURL.path)
		let resolvedBundleID = bundleID ?? Bundle(url: url)?.bundleIdentifier
		if let resolvedBundleID, !resolvedBundleID.isEmpty {
			launchedBundleIDs.insert(resolvedBundleID)
		}
	}

	func registerRunningCommand(id: UUID, command: String, workingDirectory: URL, process: Process) {
		let info = LaunchedCommandInfo(
			id: id,
			command: command,
			workingDirectory: workingDirectory,
			pid: process.processIdentifier,
			startedAt: Date()
		)
		processHandles[id] = process
		activeCommands.insert(info, at: 0)
	}

	func unregisterCommand(id: UUID) {
		processHandles.removeValue(forKey: id)
		activeCommands.removeAll { $0.id == id }
	}

	func terminateCommand(id: UUID) {
		if let process = processHandles[id], process.isRunning {
			process.terminate()
		}
		unregisterCommand(id: id)
	}

	func runningApplication(forAppURL url: URL) -> NSRunningApplication? {
		let standardizedPath = url.standardizedFileURL.path
		if let bundleID = Bundle(url: url)?.bundleIdentifier,
		   let match = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleID }) {
			return match
		}
		return NSWorkspace.shared.runningApplications.first {
			$0.bundleURL?.standardizedFileURL.path == standardizedPath
		}
	}

	func wasLaunchedByRiffRaff(url: URL) -> Bool {
		let standardizedPath = url.standardizedFileURL.path
		if launchedAppPaths.contains(standardizedPath) {
			return true
		}
		if let bundleID = Bundle(url: url)?.bundleIdentifier, launchedBundleIDs.contains(bundleID) {
			return true
		}
		return false
	}

	func wasLaunchedByRiffRaff(runningApp: NSRunningApplication) -> Bool {
		if let bundleID = runningApp.bundleIdentifier, launchedBundleIDs.contains(bundleID) {
			return true
		}
		if let path = runningApp.bundleURL?.standardizedFileURL.path, launchedAppPaths.contains(path) {
			return true
		}
		return false
	}
}
