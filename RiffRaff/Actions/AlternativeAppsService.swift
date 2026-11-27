import AppKit
import Foundation
import QuickLookUI

/// Application registered as capable of opening a given file or directory.
struct RegisteredAppOption: Identifiable, Equatable {
	let id: String
	let name: String
	let bundleID: String?
	let url: URL
	let icon: NSImage
	let isDefault: Bool

	static func == (lhs: RegisteredAppOption, rhs: RegisteredAppOption) -> Bool {
		lhs.id == rhs.id && lhs.isDefault == rhs.isDefault
	}
}

/// Discovers registered alternative openers and executes file/URL/app launches.
final class AlternativeAppsService {
	private let processTracker: LaunchedProcessTracker?

	init(processTracker: LaunchedProcessTracker? = nil) {
		self.processTracker = processTracker
	}
	/// Returns the default app followed by all alternative LaunchServices-registered apps for `targetURL`.
	func registeredApplications(for targetURL: URL) -> [RegisteredAppOption] {
		let workspace = NSWorkspace.shared
		let defaultAppURL = workspace.urlForApplication(toOpen: targetURL)?.standardizedFileURL
		let candidateURLs = workspace.urlsForApplications(toOpen: targetURL)

		var seenPaths = Set<String>()
		var defaultOption: RegisteredAppOption?
		var alternatives: [RegisteredAppOption] = []

		for rawURL in candidateURLs {
			let appURL = rawURL.standardizedFileURL
			guard !seenPaths.contains(appURL.path) else { continue }
			seenPaths.insert(appURL.path)

			let isDefault = (appURL == defaultAppURL)
			let option = makeOption(for: appURL, isDefault: isDefault)
			if isDefault {
				defaultOption = option
			} else {
				alternatives.append(option)
			}
		}

		if let defaultAppURL, defaultOption == nil {
			defaultOption = makeOption(for: defaultAppURL, isDefault: true)
		}

		alternatives.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
		if let defaultOption {
			return [defaultOption] + alternatives
		}
		return alternatives
	}

	/// Opens a file, directory, or application bundle, optionally targeting a specific opener and CLI args.
	func open(
		_ targetURL: URL, withApplicationAt appURL: URL? = nil, arguments: [String] = [],
		completion: ((Error?) -> Void)? = nil
	) {
		let config = NSWorkspace.OpenConfiguration()
		config.activates = true
		config.arguments = arguments
		let previouslyRunning = LaunchedProcessTracker.runningAppPIDs()
		let completed: @Sendable (NSRunningApplication?, Error?) -> Void = { app, error in
			Task { @MainActor in
				if error == nil {
					self.processTracker?.recordLaunch(app, excluding: previouslyRunning)
				} else {
					NSLog("RiffRaff: macOS rejected an open request")
				}
				completion?(error)
			}
		}

		if let appURL {
			NSWorkspace.shared.open([targetURL], withApplicationAt: appURL, configuration: config, completionHandler: completed)
		} else if targetURL.isFileURL && targetURL.pathExtension.caseInsensitiveCompare("app") == .orderedSame {
			NSWorkspace.shared.openApplication(at: targetURL, configuration: config, completionHandler: completed)
		} else {
			NSWorkspace.shared.open(targetURL, configuration: config, completionHandler: completed)
		}
	}

	func openURLString(
		_ urlString: String, browserBundleID: String?, arguments: [String] = [], completion: ((Error?) -> Void)? = nil
	) {
		let normalized = normalizeURLString(urlString)
		guard let url = URL(string: normalized), let scheme = url.scheme,
			  !["https", "http"].contains(scheme.lowercased()) || url.host?.isEmpty == false else {
			completion?(CocoaError(.fileReadInvalidFileName))
			return
		}
		let browserURL = browserBundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
		open(url, withApplicationAt: browserURL, arguments: arguments, completion: completion)
	}


	func revealInFinder(_ url: URL) {
		NSWorkspace.shared.activateFileViewerSelecting([url])
	}

	func copyPath(_ url: URL) {
		NSPasteboard.general.clearContents()
		NSPasteboard.general.setString(url.path, forType: .string)
	}

	@discardableResult
	func copyString(_ value: String) -> Bool {
		NSPasteboard.general.clearContents()
		return NSPasteboard.general.setString(value, forType: .string)
	}

	func previewQuickLook(_ url: URL) {
		QuickLookController.shared.preview(url: url)
	}

	private func makeOption(for appURL: URL, isDefault: Bool) -> RegisteredAppOption {
		let name = FileManager.default.displayName(atPath: appURL.path)
			.replacingOccurrences(of: ".app", with: "")
		let bundleID = Bundle(url: appURL)?.bundleIdentifier
		let icon = NSWorkspace.shared.icon(forFile: appURL.path)
		icon.size = NSSize(width: 20, height: 20)
		return RegisteredAppOption(
			id: appURL.path,
			name: name,
			bundleID: bundleID,
			url: appURL,
			icon: icon,
			isDefault: isDefault
		)
	}

	private func normalizeURLString(_ raw: String) -> String {
		if raw.contains("://") {
			return raw
		}
		return "https://\(raw)"
	}
}

/// Lightweight `QLPreviewPanel` data source for previewing selected files without leaving the keyboard.
final class QuickLookController: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
	static let shared = QuickLookController()

	private var previewURL: URL?

	var isVisible: Bool {
		QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible
	}

	func preview(url: URL) {
		previewURL = url
		guard let panel = QLPreviewPanel.shared() else { return }
		if panel.isVisible && panel.dataSource === self {
			panel.reloadData()
		} else {
			panel.dataSource = self
			panel.delegate = self
			panel.makeKeyAndOrderFront(nil)
		}
	}

	func close() {
		if QLPreviewPanel.sharedPreviewPanelExists() {
			QLPreviewPanel.shared().orderOut(nil)
		}
	}

	func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
		previewURL == nil ? 0 : 1
	}

	func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
		previewURL as NSURL?
	}
}
