import AppKit
import SwiftUI
import XCTest
@testable import RiffRaff

@MainActor
final class DocumentationScreenshotsTests: XCTestCase {
	func testCaptureLauncherScreenshots() async throws {
		guard let outputPath = ProcessInfo.processInfo.environment["RIFFRAFF_SCREENSHOT_DIR"] else {
			throw XCTSkip("Run Scripts/screenshots.sh to capture documentation screenshots.")
		}
		let output = URL(fileURLWithPath: outputPath, isDirectory: true)
		let scratch = output.appendingPathComponent("fixtures", isDirectory: true)
		try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
		defer { try? FileManager.default.removeItem(at: scratch) }

		let config = ConfigStore(configFileURL: scratch.appendingPathComponent("config.json"))
		config.config.workflows = [
			WorkflowRule(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
				name: "Build & Test Swift Package", triggerKind: .keyword, keyword: "verify",
				steps: [WorkflowStep(value: "swift build"), WorkflowStep(value: "swift test")]),
			WorkflowRule(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
				name: "Check Working Tree", triggerKind: .keyword, keyword: "check",
				steps: [WorkflowStep(value: "git status --short")]),
			WorkflowRule(id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!,
				name: "Preview README", triggerKind: .keyword, keyword: "readme",
				steps: [WorkflowStep(value: "open README.md")]),
		]
		let history = UsageTracker(historyFileURL: scratch.appendingPathComponent("history.json"))
		let processes = LaunchedProcessTracker()
		let feedback = LauncherFeedback()
		let drawer = CommandRunnerService()
		let alternatives = AlternativeAppsService()
		let workflows = WorkflowRunnerService(alternativeApps: alternatives, commandRunner: drawer)
		let sidebar = MicroSidebarBuilder(configStore: config, alternativeApps: alternatives, commandRunner: drawer,
			usageTracker: history, processTracker: processes, workflowRunner: workflows, feedback: feedback)

		let router = QueryRouter(configStore: config, usageTracker: history,
			spotlightService: SpotlightSearchService(applicationDirectories: [], includeSteamGames: false, scanSynchronously: true),
			pathBrowser: PathBrowserService(usageTracker: history), processTracker: processes)
		let launcher = LauncherView(configStore: config, queryRouter: router, sidebarBuilder: sidebar,
			directorySummary: DirectorySummaryService(), commandRunner: drawer, processTracker: processes,
			feedback: feedback, onSizeChange: { _, _, _ in }, onDismiss: { _ in }, onOpenSettings: {})

		let host = NSHostingView(rootView: launcher)
		host.sizingOptions = []
		let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 250),
			styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.appearance = NSAppearance(named: .darkAqua)
		window.contentView = host
		host.wantsLayer = true
		host.layer?.backgroundColor = NSColor(srgbRed: 0.11, green: 0.12, blue: 0.15, alpha: 1).cgColor
		defer { window.close() }

		// Mount the empty launcher before the first query so its result observer builds the sidebar.
		host.layoutSubtreeIfNeeded()
		try await Task.sleep(for: .milliseconds(180))
		router.query = "@workflow"
		window.setContentSize(NSSize(width: 760, height: 250))
		try await capture(host, at: output.appendingPathComponent("workflows.png"))
		router.query = "@colour #38BDF8"
		window.setContentSize(NSSize(width: 760, height: 232))
		try await capture(host, at: output.appendingPathComponent("colour.png"))
		router.query = "@http GET https://example.com/status"
		drawer.showPreview(title: "GET · HTTP 200 · 0.04s", workingDirectory: nil, output: """
		{
		  "status": "ok",
		  "service": "example"
		}
		""", headers: "Content-Type: application/json")
		window.setContentSize(NSSize(width: 760, height: 365))
		try await capture(host, at: output.appendingPathComponent("http-preview.png"))
	}

	private func capture(_ view: NSView, at output: URL) async throws {
		view.layoutSubtreeIfNeeded()
		try await Task.sleep(for: .milliseconds(180))
		view.layoutSubtreeIfNeeded()
		let size = view.bounds.size
		let image = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
			pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
			bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
			colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
		image.size = size
		view.cacheDisplay(in: view.bounds, to: image)
		let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
		try data.write(to: output, options: .atomic)
	}
}
