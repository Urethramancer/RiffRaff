import AppKit
import XCTest
@testable import RiffRaff

@MainActor
final class DeveloperToolTests: XCTestCase {
	func testSSHAcceptsDestinationsAndKeepsOnlyHostAndPortInHistory() throws {
		let destination = try XCTUnwrap(SSHDestination("build@fixture.example:2222"))
		XCTAssertEqual(destination.arguments, ["-p", "2222", "-l", "build", "--", "fixture.example"])
		XCTAssertEqual(destination.historyKey, "ssh:fixture.example:2222")
		XCTAssertEqual(SSHDestination("ssh://fixture@[2001:db8::1]:2200")?.hostAndPort, "[2001:db8::1]:2200")
		XCTAssertEqual(SSHDestination("fixture-alias")?.port, nil)
		for input in ["-F", "fixture -p 22", "me:fixture@host", "host;echo", "host:0", "host:65536", "host:22/command", "user@@host"] {
			XCTAssertNil(SSHDestination(input), input)
		}

		let directory = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: directory) }
		let historyURL = directory.appendingPathComponent("history.json")
		let date = Date(timeIntervalSince1970: 30)
		let records: [String: UsageTracker.Record] = [
			destination.historyKey: .init(count: 1, lastUsed: date),
			"ssh:[2001:db8::1]:2200": .init(count: 1, lastUsed: date.addingTimeInterval(-1)),
			"ssh:someone@excluded.example": .init(count: 1, lastUsed: date),
			"shell:ssh": .init(count: 10, lastUsed: date),
		]
		try JSONEncoder().encode(records).write(to: historyURL)
		let history = UsageTracker(historyFileURL: historyURL)
		let rows = DeveloperToolQuery.items(command: "ssh", argument: "", directory: directory, selectedTarget: nil,
			history: history.recentSSHDestinations(limit: 10), which: (nil, false))
		XCTAssertEqual(rows?.map(\.title), ["fixture.example:2222", "[2001:db8::1]:2200"])
		let typed = DeveloperToolQuery.items(command: "ssh", argument: destination.label, directory: directory, selectedTarget: nil,
			history: [], which: (nil, false))
		XCTAssertEqual(typed?.first?.kind, .utility(.developer(.ssh(destination))))
	}

	func testGitRoutesToCapturedAndTypedTargetsWithoutReadingThem() throws {
		let directory = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: directory) }
		let config = ConfigStore(configFileURL: directory.appendingPathComponent("config.json"))
		config.config.shellWorkingDirectory = directory.path
		let history = UsageTracker(historyFileURL: directory.appendingPathComponent("history.json"))
		let router = QueryRouter(configStore: config, usageTracker: history,
			spotlightService: SpotlightSearchService(applicationDirectories: [], includeSteamGames: false, scanSynchronously: true),
			pathBrowser: PathBrowserService(usageTracker: history))
		let app = directory.appendingPathComponent("NeverRead.app", isDirectory: true)
		router.searchGit(for: app)
		XCTAssertTrue(router.hasContextTarget)
		XCTAssertEqual(router.results.first?.kind, .utility(.developer(.git(.status, app))))
		router.query = "@git branches"
		XCTAssertEqual(router.results.first?.kind, .utility(.developer(.git(.branches, app))))
		router.query = "@git diff 'Different Fixture.txt'"
		XCTAssertEqual(router.results.first?.kind, .utility(.developer(.git(.diff, directory.appendingPathComponent("Different Fixture.txt")))))
		router.query = "@man 1 man"
		XCTAssertFalse(router.hasContextTarget)
		router.query = "@git"
		XCTAssertEqual(router.results.first?.kind, .utility(.developer(.git(.status, directory))))
	}

	func testGitFindsNearestWorktreeAndInspectsWithoutUpdatingIndexOrRunningFilters() async throws {
		let outer = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: outer) }
		let root = outer.appendingPathComponent("Nested Worktree", isDirectory: true)
		try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
		try await fixtureGit(["init", "-q", "-b", "outer"], at: outer)
		try await fixtureGit(["init", "-q", "-b", "main"], at: root)
		let file = root.appendingPathComponent("fixture.txt")
		let staged = root.appendingPathComponent("staged.txt")
		try Data("old fixture\n".utf8).write(to: file)
		try Data("*.txt filter=fixture\n".utf8).write(to: root.appendingPathComponent(".gitattributes"))
		try await fixtureGit(["add", "--", "fixture.txt", ".gitattributes"], at: root)
		try await fixtureGit(["-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
			"commit", "-qm", "Initial fixture"], at: root)
		try Data("staged fixture\n".utf8).write(to: staged)
		try await fixtureGit(["add", "--", "staged.txt"], at: root)
		try Data("updated fixture\n".utf8).write(to: file)
		try await fixtureGit(["config", "filter.fixture.clean", "/usr/bin/touch filter-invoked"], at: root)
		try await fixtureGit(["config", "filter.fixture.required", "true"], at: root)
		let marker = root.appendingPathComponent("filter-invoked")
		let index = root.appendingPathComponent(".git/index")
		let originalIndex = try Data(contentsOf: index)
		let outsideFile = outer.appendingPathComponent("outside.txt")
		let linkedFile = root.appendingPathComponent("link.txt")
		try Data().write(to: outsideFile)
		try FileManager.default.createSymbolicLink(at: linkedFile, withDestinationURL: outsideFile)

		let status = try await GitWorktree.inspect(.status, target: file)
		XCTAssertEqual(status.root.resolvingSymlinksInPath(), root.resolvingSymlinksInPath())
		let linkedRoot = try await GitWorktree.root(for: linkedFile)
		XCTAssertEqual(linkedRoot.resolvingSymlinksInPath(), root.resolvingSymlinksInPath())
		XCTAssertTrue(status.text.contains(" M fixture.txt"))
		XCTAssertTrue(status.text.contains("A  staged.txt"))
		let diff = try await GitWorktree.inspect(.diff, target: file)
		XCTAssertTrue(diff.text.contains("+updated fixture"))
		XCTAssertTrue(diff.text.contains("+staged fixture"))
		let log = try await GitWorktree.inspect(.log, target: file)
		XCTAssertTrue(log.text.contains("Initial fixture"))
		let branches = try await GitWorktree.inspect(.branches, target: file)
		XCTAssertTrue(branches.text.contains("* main"))
		XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
		XCTAssertTrue(originalIndex == (try Data(contentsOf: index)))
	}

	func testWhichKeepsFirstExecutableInConfiguredPathOrder() async throws {
		let directory = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: directory) }
		let first = directory.appendingPathComponent("First", isDirectory: true)
		let second = directory.appendingPathComponent("Second", isDirectory: true)
		let executable = "riffraff-path-fixture"
		for path in [first, second] {
			try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
			let binary = path.appendingPathComponent(executable)
			try Data().write(to: binary)
			try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
		}
		let config = ConfigStore(configFileURL: directory.appendingPathComponent("config.json"))
		config.config.useCustomCommandPath = true
		config.config.customCommandPathDirectories = [second.path, first.path]
		let history = UsageTracker(historyFileURL: directory.appendingPathComponent("history.json"))
		let router = QueryRouter(configStore: config, usageTracker: history,
			spotlightService: SpotlightSearchService(applicationDirectories: [], includeSteamGames: false, scanSynchronously: true),
			pathBrowser: PathBrowserService(usageTracker: history))
		router.query = "@which \(executable)"
		let expected = second.appendingPathComponent(executable)
		let deadline = ContinuousClock.now + .seconds(3)
		while router.results.first?.url == nil, ContinuousClock.now < deadline {
			try await Task.sleep(for: .milliseconds(25))
		}
		let match = try XCTUnwrap(router.results.first)
		XCTAssertEqual(match.kind, .utility(.whichResult(expected)))
		let sidebar = MicroSidebarBuilder(configStore: config, alternativeApps: AlternativeAppsService(),
			commandRunner: CommandRunnerService(), usageTracker: history)
		let actions = sidebar.buildActions(for: match, dismissPanel: {})
		XCTAssertEqual(actions.map(\.title), ["Copy Path", "Reveal in Finder"])
	}

	func testLocalManualAndOverstrikeFormatting() async throws {
		let page = try XCTUnwrap(ManualPage("1 man"))
		XCTAssertEqual(page.label, "man(1)")
		XCTAssertNil(ManualPage("--help"))
		XCTAssertNil(ManualPage("/tmp/fixture"))
		XCTAssertEqual(ManualPage.removeOverstrike("A\u{8}A _\u{8}B"), "A B")
		let text = try await page.load()
		XCTAssertTrue(text.contains("NAME"))
		XCTAssertFalse(text.contains("\u{8}"))
	}

	private func temporaryDirectory() throws -> URL {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
		return directory
	}

	private func fixtureGit(_ arguments: [String], at directory: URL) async throws {
		let output = try await BoundedCommand.run("/usr/bin/git", arguments: arguments, directory: directory,
			environment: ["PATH": "/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null"])
		XCTAssertEqual(output.status, 0)
	}
}
