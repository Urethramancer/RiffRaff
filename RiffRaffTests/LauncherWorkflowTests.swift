import AppKit
import XCTest
@testable import RiffRaff

@MainActor
final class LauncherWorkflowTests: XCTestCase {
	func testLegacyOptionalFieldsRoundTripWithoutAddingKeys() throws {
		let id = UUID().uuidString
		let rule = try JSONDecoder().decode(DirectoryCommandRule.self, from: Data("""
		{"id":"\(id)","name":"Build","markerFiles":["*.meh"],"command":"printf ready","runInTerminal":false}
		""".utf8))
		let step = try JSONDecoder().decode(WorkflowStep.self, from: Data("""
		{"id":"\(id)","kind":"shell_command","value":"printf ready","runInTerminal":false}
		""".utf8))
		XCTAssertFalse(rule.requireAllMarkers)
		XCTAssertNil(rule.directoryNames)
		XCTAssertNil(rule.childFileExtensions)
		XCTAssertNil(step.workingDirectory)
		XCTAssertNil(step.timeoutSeconds)
		XCTAssertNil(step.continueOnError)
		let encoded = try [JSONEncoder().encode(rule), JSONEncoder().encode(step)]
		for (data, keys) in zip(encoded, [
			["directoryNames", "childFileExtensions"], ["workingDirectory", "timeoutSeconds", "continueOnError"]
		]) {
			let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
			for key in keys { XCTAssertNil(object[key]) }
		}
		let config = try JSONDecoder().decode(RiffRaffConfig.self, from: Data("{}".utf8))
		XCTAssertEqual(config.pathCompletionMode, .fullPATH)
	}

	func testDirectoryTraitGroupsAndMarkerEvidence() throws {
		let temporary = try makeTemporaryDirectory()
		defer { try? FileManager.default.removeItem(at: temporary) }
		let project = temporary.appendingPathComponent("Project", isDirectory: true)
		let nested = project.appendingPathComponent("Nested", isDirectory: true)
		try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
		try FileManager.default.createDirectory(at: project.appendingPathComponent("Folder.SWIFT"), withIntermediateDirectories: false)
		for file in [".hidden.swift", "Nested/Inside.swift", "mehkfile"] {
			try Data().write(to: project.appendingPathComponent(file))
		}
		var rule = DirectoryCommandRule(name: "Build", markerFiles: ["missing", "mehkfile"],
			command: "printf ready", directoryNames: ["other", "PROJECT"], childFileExtensions: ["meh", ".Swift"])
		XCTAssertFalse(rule.matchesDirectory(at: project))
		try Data().write(to: project.appendingPathComponent("Main.SWIFT"))
		XCTAssertEqual(rule.matchEvidence(at: project), ["Folder: Project", "File: Main.SWIFT", "Markers: mehkfile"])
		rule.requireAllMarkers = true
		XCTAssertFalse(rule.matchesDirectory(at: project))
		rule.requireAllMarkers = false
		rule.directoryNames = ["different"]
		XCTAssertFalse(rule.matchesDirectory(at: project))
		var traitsOnly = rule
		traitsOnly.markerFiles = []
		XCTAssertTrue(CommandRunnerService().matchingCommands(for: project, rules: [traitsOnly]).isEmpty)
	}

	func testRankingKeepsExactAndPrefixClassesAndBreaksTies() throws {
		let temporary = try makeTemporaryDirectory()
		defer { try? FileManager.default.removeItem(at: temporary) }
		let tracker = UsageTracker(historyFileURL: temporary.appendingPathComponent("history.json"))
		let now = Date(timeIntervalSinceReferenceDate: 100_000)
		for _ in 0..<1000 { tracker.recordUse(for: "weak", at: now) }
		XCTAssertLessThanOrEqual(tracker.scoreBonus(for: "weak", now: now), 55)
		func item(_ id: String, _ name: String, bonus: Double = 0) throws -> LauncherItem {
			let score = try XCTUnwrap(FuzzyMatcher.score(query: "swift", candidate: name))
			return LauncherItem(id: id, kind: .file, title: name, subtitle: "", url: nil, uti: nil,
				score: score + bonus, icon: NSImage(), matchClass: FuzzyMatcher.matchClass(for: score))
		}
		let items = try [
			item("weak", "My Swift", bonus: tracker.scoreBonus(for: "weak", now: now)),
			item("prefix-b", "Swift Build"), item("prefix-a", "Swift Build"), item("exact", "Swift")
		]
		XCTAssertEqual(items.sorted(by: LauncherItem.ranksBefore).map(\.id), ["exact", "prefix-a", "prefix-b", "weak"])
	}

	func testPATHModesDuplicatesAndUnboundedCommonPrefix() throws {
		let temporary = try makeTemporaryDirectory()
		defer { try? FileManager.default.removeItem(at: temporary) }
		let local = temporary.appendingPathComponent("ls")
		try Data("#!/bin/sh\n".utf8).write(to: local)
		try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: local.path)
		XCTAssertEqual(ShellCommandService.discover(in: ["/bin", temporary.path]).first { $0.name == "ls" }?.isSystem, true)
		XCTAssertEqual(ShellCommandService.discover(in: [temporary.path, "/bin"]).first { $0.name == "ls" }?.isSystem, false)

		let candidates = [
			ShellCommandService.Executable(name: "ls", isSystem: true),
			.init(name: "lsappinfo", isSystem: true), .init(name: "lsof", isSystem: false)
		]
		XCTAssertEqual(ShellCommandService.eligible(candidates, prefix: "ls", mode: .hideSystemForShortPrefixes).map(\.name), ["ls", "lsof"])
		XCTAssertEqual(ShellCommandService.eligible(candidates, prefix: "lsa", mode: .hideSystemForShortPrefixes).map(\.name), ["lsappinfo"])
		XCTAssertEqual(ShellCommandService.ranked(candidates, prefix: "l", mode: .preferNonSystem,
			scores: ["ls": 10]).map(\.name), ["lsof", "ls", "lsappinfo"])
		let many = (0..<600).map { ShellCommandService.Executable(name: "tool-a\($0)", isSystem: false) }
			+ [.init(name: "tool-other", isSystem: false)]
		XCTAssertEqual(ShellCommandService.tabComplete(currentInput: "!too", index: many, mode: .fullPATH, selectedItem: nil), "!tool-")
	}

	func testWorkflowPreviewResolvesPathsWithoutRunningOrRecording() throws {
		let temporary = try makeTemporaryDirectory()
		defer { try? FileManager.default.removeItem(at: temporary) }
		let history = UsageTracker(historyFileURL: temporary.appendingPathComponent("history.json"))
		let drawer = CommandRunnerService()
		let workflow = WorkflowRule(name: "Example", steps: [
			WorkflowStep(value: "touch {dir}/ran", workingDirectory: "child", timeoutSeconds: 2, continueOnError: true),
			WorkflowStep(kind: .copyToClipboard, value: "{query}: {prev}"),
			WorkflowStep(value: "pwd", runInTerminal: true, workingDirectory: "~")
		])
		WorkflowRunnerService(alternativeApps: AlternativeAppsService(), commandRunner: drawer, usageTracker: history)
			.preview(workflow: workflow, targetURL: temporary, queryArgument: "example")
		XCTAssertTrue(drawer.isDrawerVisible)
		XCTAssertFalse(drawer.canRerun)
		for part in ["1. Run Shell Command", temporary.appendingPathComponent("child").path, "2.0s timeout",
					"On failure: continue", "example: [pending output from step 1]", "advance on hand-off acceptance"] {
			XCTAssertTrue(drawer.outputText.contains(part), part)
		}
		XCTAssertFalse(FileManager.default.fileExists(atPath: temporary.appendingPathComponent("ran").path))
		XCTAssertEqual(history.scoreBonus(for: "workflow:\(workflow.id)"), 0)
	}

	func testWorkflowTimeoutStopsChildAndPreservesFailureAfterContinuation() async throws {
		let temporary = try makeTemporaryDirectory()
		defer { try? FileManager.default.removeItem(at: temporary) }
		let drawer = CommandRunnerService()
		let runner = WorkflowRunnerService(alternativeApps: AlternativeAppsService(), commandRunner: drawer)
		let workflow = WorkflowRule(name: "Timeout", steps: [
			WorkflowStep(value: "(/bin/sleep 0.75; /usr/bin/touch child-survived) & wait", timeoutSeconds: 0.15, continueOnError: true),
			WorkflowStep(value: "printf 'continued\\n'"),
			WorkflowStep(value: "pwd", workingDirectory: "missing")
		])
		runner.run(workflow: workflow, targetURL: temporary)
		for _ in 0..<100 where drawer.isRunning { try await Task.sleep(for: .milliseconds(25)) }
		XCTAssertFalse(drawer.isRunning)
		XCTAssertEqual(drawer.exitCode, 124)
		XCTAssertTrue(drawer.outputText.contains("Step 1 · Run Shell Command: Shell command timed out."))
		XCTAssertTrue(drawer.outputText.contains("continued"))
		XCTAssertTrue(drawer.outputText.contains("Invalid working directory"))
		try await Task.sleep(for: .milliseconds(800))
		XCTAssertFalse(FileManager.default.fileExists(atPath: temporary.appendingPathComponent("child-survived").path))
	}

	func testStaleWorkflowCannotReplaceNewerDrawerOutput() async throws {
		let drawer = CommandRunnerService()
		let runner = WorkflowRunnerService(alternativeApps: AlternativeAppsService(), commandRunner: drawer)
		let temporary = try makeTemporaryDirectory()
		defer { try? FileManager.default.removeItem(at: temporary) }
		let original = WorkflowRule(name: "Original", steps: [WorkflowStep(value: "/bin/sleep 0.25 && /usr/bin/touch completed")])
		runner.run(workflow: original, targetURL: temporary)
		try await Task.sleep(for: .milliseconds(100))
		runner.preview(workflow: WorkflowRule(name: "Replacement", steps: [WorkflowStep(value: "printf replacement")]))
		let completed = temporary.appendingPathComponent("completed").path
		for _ in 0..<50 where !FileManager.default.fileExists(atPath: completed) {
			try await Task.sleep(for: .milliseconds(20))
		}
		try await Task.sleep(for: .milliseconds(50))
		XCTAssertTrue(FileManager.default.fileExists(atPath: completed))
		XCTAssertEqual(drawer.activeCommand, "Preview Workflow · Replacement")
		XCTAssertTrue(drawer.outputText.contains("printf replacement"))
		XCTAssertNil(drawer.exitCode)
	}

	func testBulkRevalidationExcludesReplacementsUntrackedAndNewTargets() {
		let firstLaunch = Date(timeIntervalSinceReferenceDate: 100)
		let location = URL(fileURLWithPath: "/Applications/Disposable.app")
		func app(_ pid: pid_t, launch: Date = firstLaunch) -> AppInstance {
			AppInstance(pid: pid, launchDate: launch, bundleURL: location, bundleID: "example.disposable")
		}
		let valid = app(123)
		let exited = app(456)
		let replacement = app(456, launch: firstLaunch.addingTimeInterval(1))
		let neverTracked = app(789)
		let newTarget = app(321)
		XCTAssertEqual(LaunchedProcessTracker.revalidatedTargets([valid, exited, neverTracked],
			tracked: [valid, exited, newTarget], live: [valid, replacement, neverTracked, newTarget]), [valid])
	}

	private func makeTemporaryDirectory() throws -> URL {
		let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
		try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
		return url
	}
}
