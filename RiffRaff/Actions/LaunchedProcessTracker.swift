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
	var processIdentity: ProcessIdentity? = nil
}

/// A PID combined with properties that distinguish a replacement instance of the same app.
nonisolated struct AppInstance: Hashable, Sendable {
	let pid: pid_t
	let launchDate: Date
	let bundleURL: URL?
	let bundleID: String?

	init(pid: pid_t, launchDate: Date, bundleURL: URL?, bundleID: String?) {
		self.pid = pid
		self.launchDate = launchDate
		self.bundleURL = bundleURL
		self.bundleID = bundleID
	}

	init?(_ app: NSRunningApplication) {
		guard app.processIdentifier > 0, let launchDate = app.launchDate else { return nil }
		self.init(pid: app.processIdentifier, launchDate: launchDate,
			bundleURL: app.bundleURL?.standardizedFileURL, bundleID: app.bundleIdentifier)
	}

	func resolve() -> NSRunningApplication? {
		guard let app = NSRunningApplication(processIdentifier: pid),
			  !app.isTerminated, AppInstance(app) == self else { return nil }
		return app
	}
}

/// Tracks app instances and background commands launched through Riff-Raff.
@Observable
final class LaunchedProcessTracker {
	private(set) var activeCommands: [LaunchedCommandInfo] = []
	private(set) var launchedInstances: Set<AppInstance> = []
	var frontmostAtLauncherOpen: AppInstance?
	private var stopCommands: [UUID: () -> Void] = [:]
	@ObservationIgnored private var runningAppsByPathCache: [String: NSRunningApplication]?
	@ObservationIgnored private var workspaceObservers: [NSObjectProtocol] = []

	init() {
		let center = NSWorkspace.shared.notificationCenter
		workspaceObservers = [
			center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] _ in
				self?.runningAppsByPathCache = nil
			},
			center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
				self?.runningAppsByPathCache = nil
			}
		]
	}

	deinit {
		let center = NSWorkspace.shared.notificationCenter
		for observer in workspaceObservers {
			center.removeObserver(observer)
		}
	}

	static func runningAppPIDs() -> Set<pid_t> {
		Set(NSWorkspace.shared.runningApplications.map(\.processIdentifier))
	}

	func recordLaunch(_ app: NSRunningApplication?, excluding previouslyRunning: Set<pid_t>) {
		guard let app, let instance = AppInstance(app), !previouslyRunning.contains(instance.pid),
			  instance.pid != ProcessInfo.processInfo.processIdentifier,
			  instance.bundleURL != nil, !app.isTerminated else { return }
		launchedInstances.insert(instance)
	}

	func liveTrackedApps() -> [NSRunningApplication] {
		let live = launchedInstances.compactMap { $0.resolve() }
		let identities = Set(live.compactMap(AppInstance.init))
		if identities != launchedInstances { launchedInstances = identities }
		return live.sorted {
			let a = $0.localizedName ?? ""
			let b = $1.localizedName ?? ""
			if a != b { return a < b }
			return $0.processIdentifier < $1.processIdentifier
		}
	}

	static func revalidatedTargets(
		_ targets: [AppInstance], tracked: Set<AppInstance>, live: Set<AppInstance>
	) -> [AppInstance] {
		targets.filter { tracked.contains($0) && live.contains($0) }
	}

	func registerRunningCommand(id: UUID, command: String, workingDirectory: URL, process: Process, stop: (() -> Void)? = nil) {
		let identity = ProcessIdentity.read(process.processIdentifier)
		stopCommands[id] = {
			guard process.isRunning, let identity, ProcessIdentity.read(identity.pid) == identity else { return }
			if let stop {
				stop()
			} else {
				process.terminate()
			}
		}
		let info = LaunchedCommandInfo(id: id, command: command, workingDirectory: workingDirectory,
			pid: process.processIdentifier, startedAt: Date(), processIdentity: identity)
		activeCommands.insert(info, at: 0)
	}

	func unregisterCommand(id: UUID) {
		stopCommands.removeValue(forKey: id)
		activeCommands.removeAll { $0.id == id }
	}

	func terminateCommand(id: UUID) {
		stopCommands[id]?()
	}

	func runningApplication(forAppURL url: URL) -> NSRunningApplication? {
		let path = url.standardizedFileURL.path
		if let cached = runningAppsByPathCache {
			if let match = cached[path] {
				if !match.isTerminated { return match }
				runningAppsByPathCache = nil
			} else {
				return nil
			}
		}

		var map: [String: NSRunningApplication] = [:]
		for app in NSWorkspace.shared.runningApplications where !app.isTerminated {
			if let bundlePath = app.bundleURL?.standardizedFileURL.path, map[bundlePath] == nil {
				map[bundlePath] = app
			}
		}
		runningAppsByPathCache = map
		return map[path]
	}

	func wasLaunchedByRiffRaff(url: URL) -> Bool {
		guard let app = runningApplication(forAppURL: url) else { return false }
		return wasLaunchedByRiffRaff(runningApp: app)
	}

	func wasLaunchedByRiffRaff(runningApp: NSRunningApplication) -> Bool {
		guard let instance = AppInstance(runningApp) else { return false }
		return launchedInstances.contains(instance)
	}

	func hideOtherApps() -> Int {
		let apps = NSWorkspace.shared.runningApplications.filter {
			$0.activationPolicy == .regular && !$0.isHidden && !$0.isTerminated
				&& $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
				&& AppInstance($0) != frontmostAtLauncherOpen
		}
		return apps.filter { $0.hide() }.count
	}
}
