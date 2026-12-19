import AppKit
import XCTest
@testable import RiffRaff

@MainActor
final class LauncherCommandsTests: XCTestCase {
	func testDirectWebAddressesAndSearchTermsRouteSeparately() {
		let addresses = [
			("example.org", "https://example.org"),
			("  sub.example.org:8443/docs?q=a%20b#top  ", "https://sub.example.org:8443/docs?q=a%20b#top"),
			("http://example.org:8080", "http://example.org:8080"),
			("https://example.org/", "https://example.org/"),
			("https:example.org", "https://example.org"),
			("http://[::1]:8080/", "http://[::1]:8080/")
		]
		for (input, expected) in addresses {
			XCTAssertEqual(QueryRouter.classifyMode(query: input, keywords: []), .webURL(URL(string: expected)!), input)
		}
		for input in [
			"example.org setup", "someone@example.org", "https://", "example..org",
			"ftp://example.org", "12.5", "Safari",
			"README.md", "Package.swift", "config.json", "a.b", "foo.v2"
		] {
			XCTAssertEqual(QueryRouter.classifyMode(query: input, keywords: []), .search, input)
		}
		XCTAssertEqual(QueryRouter.classifyMode(query: "!open https://example.org", keywords: []),
			.shellCommand(command: "open https://example.org"))
	}

	func testBoundedCommandStreamsLargeStdinWithoutDeadlock() async throws {
		let payload = Data(repeating: UInt8(ascii: "x"), count: 160 * 1024)
		let output = try await BoundedCommand.run(
			"/bin/cat",
			arguments: [],
			timeout: .seconds(5),
			byteLimit: 200 * 1024,
			input: payload
		)
		XCTAssertFalse(output.timedOut)
		XCTAssertEqual(output.status, 0)
		XCTAssertEqual(output.data.count, payload.count)
	}

	func testFeedbackShowCancelsActiveOperation() {
		let feedback = LauncherFeedback()
		var cancelled = false
		feedback.showProgress("Working…") { cancelled = true }
		XCTAssertTrue(feedback.hasActiveProgress)
		feedback.show("Replaced")
		XCTAssertTrue(cancelled)
		XCTAssertFalse(feedback.hasActiveProgress)
	}

	func testDirectWebAddressResultsOfferDefaultAndAlternativeBrowsers() throws {
		let url = try XCTUnwrap(URL(string: "https://example.org/path"))
		let defaultApp = URL(fileURLWithPath: "/Applications/Default.app")
		let alternateApp = URL(fileURLWithPath: "/Applications/Alternate.app")
		let apps = [
			RegisteredAppOption(id: defaultApp.path, name: "Default", bundleID: nil, url: defaultApp, icon: NSImage(), isDefault: true),
			RegisteredAppOption(id: alternateApp.path, name: "Alternate", bundleID: nil, url: alternateApp, icon: NSImage(), isDefault: false)
		]
		let items = QueryRouter.webURLOpenItems(for: url, applications: apps)
		XCTAssertEqual(items.map(\.title), ["Open in Default", "Open in Alternate"])
		XCTAssertEqual(items.map(\.url), [url, url])
		XCTAssertEqual(items.map(\.kind), [.utility(.openWebURL(applicationURL: defaultApp)), .utility(.openWebURL(applicationURL: alternateApp))])
		XCTAssertEqual(QueryRouter.webURLOpenItems(for: url, applications: []).map(\.kind),
			[.utility(.openWebURL(applicationURL: nil))])

		let temporary = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: temporary) }
		let config = ConfigStore(configFileURL: temporary.appendingPathComponent("config.json"))
		config.config.webSearchEnabled = false
		let history = UsageTracker(historyFileURL: temporary.appendingPathComponent("history.json"))
		let router = QueryRouter(configStore: config, usageTracker: history,
			spotlightService: SpotlightSearchService(applicationDirectories: [], includeSteamGames: false, scanSynchronously: true),
			pathBrowser: PathBrowserService(usageTracker: history))
		router.query = "example.org/path"
		XCTAssertEqual(router.mode, .webURL(url))
		XCTAssertFalse(router.isSearchingSpotlight)
		XCTAssertNil(router.webSearchResult)
		XCTAssertNil(router.webSearchTerms)
		XCTAssertEqual(router.results.first?.url, url)
	}

	func testWebSearchDefaultsToFirstEngineAndPreservesCalculator() throws {
		let temporary = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: temporary) }
		let config = ConfigStore(configFileURL: temporary.appendingPathComponent("config.json"))
		let engine = KeywordRule(keyword: "web", title: "Search Fixture", actionKind: .urlTemplate,
			template: "https://search.example.invalid/", searchQuery: "?q={query}")
		config.config.keywords.insert(engine, at: 0)
		config.config.maxResults = 2
		let history = UsageTracker(historyFileURL: temporary.appendingPathComponent("history.json"))
		let spotlight = SpotlightSearchService(applicationDirectories: [], includeSteamGames: false, scanSynchronously: true)
		let router = QueryRouter(configStore: config, usageTracker: history, spotlightService: spotlight,
			pathBrowser: PathBrowserService(usageTracker: history))

		router.query = "2 + 2"
		XCTAssertEqual(router.results.count, 2)
		XCTAssertEqual(router.results.first?.kind, .utility(.calculator(expression: "2 + 2", result: "4")))
		let result = try XCTUnwrap(router.webSearchResult)
		XCTAssertEqual(result, router.results.last)
		let url = try XCTUnwrap(result.url)
		XCTAssertEqual(url.host, "search.example.invalid")
		XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
			[URLQueryItem(name: "q", value: "2 + 2")])

		config.config.maxResults = 1
		router.refresh()
		XCTAssertEqual(router.results.map(\.kind), [.utility(.calculator(expression: "2 + 2", result: "4"))])
		XCTAssertEqual(router.webSearchResult?.url, url)

		router.query = "d brave latest"
		XCTAssertNil(router.webSearchResult)
		XCTAssertEqual(router.results.first?.url?.absoluteString, "https://duckduckgo.com/?q=brave%20latest")

		config.config.webSearchEnabled = false
		router.query = "2 + 2"
		XCTAssertEqual(router.results.count, 1)
		XCTAssertNil(router.webSearchResult)
	}

	func testYouTubeKeywordKeepsTheSelectedBrowserAndEncodesTerms() throws {
		var rule = try XCTUnwrap(RiffRaffConfig.defaultConfig.keywords.first { $0.keyword == "you" })
		rule.browserBundleID = "net.example.fixture-browser"
		let temporary = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: temporary) }
		let config = ConfigStore(configFileURL: temporary.appendingPathComponent("config.json"))
		config.config.keywords = [rule]
		let history = UsageTracker(historyFileURL: temporary.appendingPathComponent("history.json"))
		let router = QueryRouter(configStore: config, usageTracker: history,
			spotlightService: SpotlightSearchService(applicationDirectories: [], includeSteamGames: false, scanSynchronously: true),
			pathBrowser: PathBrowserService(usageTracker: history))
		router.query = "you ferrets & café + 10%"
		guard case .keywordAction(let selected, _, let target) = router.results.first?.kind else {
			return XCTFail("Expected the YouTube keyword action")
		}
		XCTAssertEqual(selected.browserBundleID, rule.browserBundleID)
		XCTAssertEqual(URLComponents(string: target)?.queryItems, [URLQueryItem(name: "search_query", value: "ferrets & café + 10%")])
		XCTAssertNil(router.webSearchResult)
	}

	func testWebSearchAndInputHistorySettingsDecodeLegacyConfig() throws {
		let legacy = try JSONDecoder().decode(RiffRaffConfig.self, from: Data(#"{"keywords":[]}"#.utf8))
		XCTAssertEqual(legacy.inputHistoryLimit, 50)
		XCTAssertTrue(legacy.keywords.isEmpty)
		let disabled = try JSONDecoder().decode(RiffRaffConfig.self, from: Data(#"{"webSearchTemplate":"","inputHistoryLimit":-2}"#.utf8))
		XCTAssertFalse(disabled.webSearchEnabled)
		XCTAssertEqual(disabled.inputHistoryLimit, 0)
		let custom = try JSONDecoder().decode(RiffRaffConfig.self,
			from: Data(#"{"webSearchTemplate":"https://fixture.example/?find={query}","inputHistoryLimit":10}"#.utf8))
		XCTAssertEqual(custom.defaultSearchEngine?.searchFields?.query, "find={query}")
		XCTAssertEqual(custom.defaultSearchEngine?.searchFields?.url, "https://fixture.example/")
		XCTAssertEqual(custom.inputHistoryLimit, 10)
		let reloaded = try JSONDecoder().decode(RiffRaffConfig.self, from: JSONEncoder().encode(custom))
		XCTAssertEqual(reloaded.defaultSearchEngine, custom.defaultSearchEngine)
		XCTAssertNil(KeywordRule.webSearchURL(template: "file:///tmp/{query}", query: "fixture"))
		XCTAssertNil(KeywordRule.webSearchURL(template: "https://search.example.invalid/", query: "fixture"))
	}

	func testWebSearchRanksAheadOfWeakMatchesAndKeepsStrongLocalMatchesFirst() {
		let engine = RiffRaffConfig.defaultConfig.searchEngines[0]
		let web = LauncherItem(id: "web", kind: .utility(.webSearch(rule: engine, terms: "fixture", url: URL(string: "https://fixture.example")!)),
			title: "Search", subtitle: "", url: nil, uti: nil, score: 0, icon: NSImage())
		let weak = LauncherItem(id: "weak", kind: .file, title: "Notes on the fixture", subtitle: "", url: nil,
			uti: nil, score: 450, icon: NSImage(), matchClass: 1)
		let exact = LauncherItem(id: "exact", kind: .directory, title: "Fixture", subtitle: "", url: nil,
			uti: nil, score: 1000, icon: NSImage(), matchClass: 3)
		let acronym = LauncherItem(id: "acronym", kind: .application, title: "Visual Studio Code", subtitle: "",
			url: nil, uti: nil, score: 670, icon: NSImage())
		XCTAssertEqual(QueryRouter.orderSearchResults([weak], web: web, terms: "fixture", limit: 2).map(\.id), ["web", "weak"])
		XCTAssertEqual(QueryRouter.orderSearchResults([exact, weak], web: web, terms: "fixture", limit: 2).map(\.id), ["exact", "weak"])
		XCTAssertEqual(QueryRouter.orderSearchResults([acronym], web: web, terms: "vsc", limit: 2).map(\.id), ["acronym", "web"])
	}

	func testSearchSidebarUsesEngineOrderAndSkipsHiddenRules() throws {
		let temporary = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: temporary) }
		let config = ConfigStore(configFileURL: temporary.appendingPathComponent("config.json"))
		var engines = config.config.searchEngines
		engines.swapAt(0, 2)
		engines[0].showInSidebar = false
		config.config.keywords = engines
		XCTAssertEqual(config.config.defaultSearchEngine?.keyword, "you")
		let restored = try JSONDecoder().decode(RiffRaffConfig.self, from: JSONEncoder().encode(config.config))
		XCTAssertEqual(restored.searchEngines, engines)
		let history = UsageTracker(historyFileURL: temporary.appendingPathComponent("history.json"))
		let sidebar = MicroSidebarBuilder(configStore: config, alternativeApps: AlternativeAppsService(),
			commandRunner: CommandRunnerService(), usageTracker: history)
		let item = LauncherItem(id: "web", kind: .utility(.webSearch(rule: engines[0], terms: "fixture",
			url: try XCTUnwrap(engines[0].searchURL(for: "fixture")))), title: "Search", subtitle: "",
			url: nil, uti: nil, score: 0, icon: NSImage())
		let actions = sidebar.buildActions(for: item, webSearchTerms: "fixture", dismissPanel: {})
		XCTAssertEqual(actions.map(\.title), Array(engines.dropFirst().map(\.displayTitle)))
		XCTAssertEqual(actions.map(\.shortcutNumber), [1, 2, 3])
	}

	func testInputHistoryBoundsRecallAndRestoresTheDraft() {
		var history = LauncherInputHistory()
		for input in ["old", "!echo fixture", "d brave latest", "!echo fixture"] {
			history.record(input, limit: 2)
		}
		XCTAssertEqual(history.entries, ["!echo fixture", "d brave latest"])
		XCTAssertEqual(history.older(from: "unfinished"), "!echo fixture")
		history.inputChanged(to: "!echo fixture")
		XCTAssertEqual(history.older(from: "!echo fixture"), "d brave latest")
		XCTAssertEqual(history.older(from: "d brave latest"), "d brave latest")
		XCTAssertEqual(history.newer(), "!echo fixture")
		XCTAssertEqual(history.newer(), "unfinished")
		XCTAssertFalse(history.isBrowsing)
		_ = history.older(from: "")
		history.inputChanged(to: "!echo edited")
		XCTAssertNil(history.newer())
		history.applyLimit(0)
		XCTAssertNil(history.older(from: ""))
	}

	func testInputHistoryCategoriesLimitsAndPersistence() throws {
		let temporary = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: temporary) }
		let historyURL = temporary.appendingPathComponent("input-history.json")

		var config = RiffRaffConfig.defaultConfig
		config.inputHistoryLimit = 4
		config.setInputHistoryRule(InputHistoryRule(enabled: true, limit: 2), for: .atCommands)
		config.setInputHistoryRule(InputHistoryRule(enabled: false, limit: 10), for: .clipboardQueries)
		config.setInputHistoryRule(InputHistoryRule(enabled: true, limit: 1), for: .shellCommands)

		var history = LauncherInputHistory(fileURL: historyURL)
		history.record("@days until xmas", category: .atCommands, config: config)
		history.record("cb secret", category: .clipboardQueries, config: config)
		history.record("!ls -la", category: .shellCommands, config: config)
		history.record("!git status", category: .shellCommands, config: config)
		history.record("@hours since 12:00 UTC", category: .atCommands, config: config)
		history.record("@help", category: .atCommands, config: config)
		history.record("Safari", category: .searches, config: config)

		XCTAssertEqual(history.entries, ["Safari", "@help", "@hours since 12:00 UTC", "!git status"])

		// Disabling @-commands removes existing @-command entries.
		config.setInputHistoryRule(InputHistoryRule(enabled: false, limit: 2), for: .atCommands)
		history.applyConfig(config)
		XCTAssertEqual(history.entries, ["Safari", "!git status"])

		// Verify QueryMode classification covers all history categories.
		XCTAssertEqual(QueryMode.internalCommand(query: "help").historyCategory, .atCommands)
		XCTAssertEqual(QueryMode.shellCommand(command: "ls").historyCategory, .shellCommands)
		XCTAssertEqual(QueryMode.search.historyCategory, .searches)
		XCTAssertEqual(QueryMode.clipboardHistory(filter: "").historyCategory, .clipboardQueries)
		XCTAssertNil(QueryMode.empty.historyCategory)

		// Verify persistence round-trip.
		let expectation = expectation(description: "Save input history")
		DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.15) {
			expectation.fulfill()
		}
		wait(for: [expectation], timeout: 2.0)

		let reloaded = LauncherInputHistory(fileURL: historyURL)
		XCTAssertEqual(reloaded.entries, ["Safari", "!git status"])

		// Verify config round-trip of inputHistoryRules.
		let encoded = try JSONEncoder().encode(config)
		let decoded = try JSONDecoder().decode(RiffRaffConfig.self, from: encoded)
		XCTAssertEqual(decoded.inputHistoryRule(for: .atCommands), InputHistoryRule(enabled: false, limit: 2))
		XCTAssertEqual(decoded.inputHistoryRule(for: .shellCommands), InputHistoryRule(enabled: true, limit: 1))
	}

	func testSteamAndItsIndexedBundleShareOneSearchResult() throws {
		let temporary = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: temporary) }
		let install = temporary.appendingPathComponent("Vampire Survivors", isDirectory: true)
		let bundle = install.appendingPathComponent("Vampire_Survivors.app", isDirectory: true)
		let sameTitleURL = temporary.appendingPathComponent("Vampire Survivors.app")
		let indexedGame = SpotlightSearchService.AppEntry(url: bundle, name: "Vampire_Survivors",
			aliases: ["VampireSurvivors", "Night Arcade"], icon: NSImage())
		let sameTitleApp = SpotlightSearchService.AppEntry(url: sameTitleURL, name: "Vampire Survivors", aliases: [], icon: NSImage())
		let game = SteamGame(appID: "100", name: "Vampire Survivors", installDirURL: install, appBundleURL: bundle)
		let history = UsageTracker(historyFileURL: temporary.appendingPathComponent("history.json"))
		func search(_ query: String, games: [SteamGame] = []) -> [LauncherItem] {
			SpotlightSearchService.rankApplications([indexedGame, sameTitleApp], steamGames: games,
				query: query, usageTracker: history, limit: 20)
		}
		let results = search("vs", games: [game])
		XCTAssertEqual(Set(results.map(\.id)), Set(["steam:100", "app:\(sameTitleURL.path)"]))
		let aliasMatches = search("Night Arcade", games: [game])
		XCTAssertEqual(aliasMatches.map(\.id), ["steam:100"])
		XCTAssertEqual(aliasMatches.first?.matchClass, 3)
		XCTAssertEqual(aliasMatches.first?.url, game.launchURL)
		XCTAssertEqual(search("Night Arcade").first?.url, bundle)
	}

	func testRecentLaunchesUseExistingHistoryAndSkipMissingTargets() throws {
		let temporary = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: temporary) }
		let old = temporary.appendingPathComponent("Older.txt")
		let newer = temporary.appendingPathComponent("New Folder", isDirectory: true)
		let install = temporary.appendingPathComponent("Steam Fixture", isDirectory: true)
		let bundle = install.appendingPathComponent("Game.app", isDirectory: true)
		try Data().write(to: old)
		try FileManager.default.createDirectory(at: newer, withIntermediateDirectories: false)
		let game = SteamGame(appID: "123", name: "Steam Fixture", installDirURL: install, appBundleURL: bundle)
		let steamURL = try XCTUnwrap(game.launchURL)
		let missing = temporary.appendingPathComponent("Missing.txt")
		let entries = [old.path, steamURL.absoluteString, bundle.path, newer.path, missing.path, "shell:tool", "workflow:fixture"]
		let records = Dictionary(uniqueKeysWithValues: entries.enumerated().map { offset, key in
			(key, UsageTracker.Record(count: 1, lastUsed: Date(timeIntervalSince1970: Double(offset + 1))))
		})
		let historyURL = temporary.appendingPathComponent("history.json")
		try JSONEncoder().encode(records).write(to: historyURL)
		let history = UsageTracker(historyFileURL: historyURL)
		XCTAssertEqual(history.recentLaunchKeys(), Array(entries.prefix(5).reversed()))

		func results(filter: String = "", excluded: [String] = []) -> [LauncherItem] {
			RecentLaunches.items(keys: history.recentLaunchKeys(), apps: [], steamGames: [game],
				filter: filter, limit: 10, excludedPatterns: excluded, includeExcluded: false)
		}
		XCTAssertEqual(results().map(\.url), [newer, steamURL, old])
		XCTAssertEqual(results().map(\.kind), [.directory, .steamGame(appID: "123"), .file])
		XCTAssertEqual(results(filter: "Older.txt").map(\.url), [old])
		XCTAssertEqual(results(excluded: [newer.path]).map(\.url), [steamURL, old])
	}

	func testSystemCommandRoutingAndWorkflowTargets() throws {
		let temporary = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: temporary) }
		let config = ConfigStore(configFileURL: temporary.appendingPathComponent("config.json"))
		let history = UsageTracker(historyFileURL: temporary.appendingPathComponent("history.json"))
		let spotlight = SpotlightSearchService(applicationDirectories: [], includeSteamGames: false, scanSynchronously: true)
		let router = QueryRouter(configStore: config, usageTracker: history, spotlightService: spotlight,
			pathBrowser: PathBrowserService(usageTracker: history))
		let file = temporary.appendingPathComponent("Example.swift")
		try Data().write(to: file)
		let keyword = WorkflowRule(name: "Search Docs", triggerKind: .keyword, keyword: "docs")
		let fileRule = WorkflowRule(name: "Inspect Swift", triggerKind: .file, markerFiles: ["*.swift"])
		let directoryRule = WorkflowRule(name: "Directory Only")
		config.config.workflows = [keyword, fileRule, directoryRule]

		router.query = "@sleep"
		XCTAssertEqual(router.results.first?.kind, .utility(.sleepMac))
		router.query = "@reindex"
		XCTAssertEqual(router.results.first?.kind, .utility(.reindex))
		router.query = "@uptime"
		XCTAssertEqual(router.results.first?.kind, .utility(.informational))
		XCTAssertTrue(router.results.first?.title.hasPrefix("Up for ") == true)

		router.query = "@workflow"
		XCTAssertEqual(router.results.map(\.kind), [.workflowAction(rule: keyword, argument: "")])
		router.query = "@workflow docs Swift language"
		XCTAssertEqual(router.results.first?.kind, .workflowAction(rule: keyword, argument: "Swift language"))
		router.searchWorkflows(for: file)
		router.query = "@workflow inspect"
		XCTAssertEqual(router.results.map(\.kind), [.workflowAction(rule: fileRule, argument: "")])
		XCTAssertEqual(router.results.first?.url, file)
		router.searchWorkflows(for: temporary)
		XCTAssertEqual(router.results.map(\.kind), [.workflowAction(rule: directoryRule, argument: "")])
		router.query = ""
		router.query = "@workflow"
		XCTAssertEqual(router.results.map(\.kind), [.workflowAction(rule: keyword, argument: "")])
	}

	func testFrequentLaunchesCombineSteamAliasesAndBreakTiesByRecencyAndID() {
		let install = URL(fileURLWithPath: "/Games/Fixture")
		let bundle = install.appendingPathComponent("Game.app")
		let game = SteamGame(appID: "123", name: "Fixture", installDirURL: install, appBundleURL: bundle)
		let gameKey = "steam://rungameid/123"
		let old = Date(timeIntervalSince1970: 20)
		let recent = Date(timeIntervalSince1970: 30)
		let records: [String: UsageTracker.Record] = [
			bundle.path: .init(count: 3, lastUsed: old),
			gameKey: .init(count: 3, lastUsed: recent),
			"/C": .init(count: 4, lastUsed: recent),
			"/B": .init(count: 4, lastUsed: recent),
			"/A": .init(count: 4, lastUsed: old),
		]
		XCTAssertEqual(RecentLaunches.orderedKeys(records: records, steamGames: [game], frequent: true,
			excludedPatterns: [], includeExcluded: false), [gameKey, "/B", "/C", "/A"])
		XCTAssertEqual(RecentLaunches.orderedKeys(records: records, steamGames: [game], frequent: true,
			excludedPatterns: [bundle.path], includeExcluded: false), ["/B", "/C", "/A", gameKey])
	}

	func testShellHistoryRoutesToEditingAndUsesExecutableOnly() throws {
		let temporary = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: temporary) }
		let config = ConfigStore(configFileURL: temporary.appendingPathComponent("config.json"))
		let historyURL = temporary.appendingPathComponent("history.json")
		let older = Date(timeIntervalSince1970: 10)
		let newer = Date(timeIntervalSince1970: 20)
		let records: [String: UsageTracker.Record] = [
			"shell:ls": .init(count: 3, lastUsed: older),
			"shell:tool": .init(count: 1, lastUsed: newer),
			"shell:/other/tool": .init(count: 5, lastUsed: newer)
		]
		try JSONEncoder().encode(records).write(to: historyURL)
		let history = UsageTracker(historyFileURL: historyURL)
		let router = QueryRouter(configStore: config, usageTracker: history,
			spotlightService: SpotlightSearchService(applicationDirectories: [], includeSteamGames: false, scanSynchronously: true),
			pathBrowser: PathBrowserService(usageTracker: history))
		router.query = "@recent shell"
		XCTAssertEqual(router.results.map(\.title), ["tool", "ls"])
		router.query = "@frequent shell"
		XCTAssertEqual(router.results.map(\.title), ["ls", "tool"])

		let drawer = CommandRunnerService()
		let sidebar = MicroSidebarBuilder(configStore: config, alternativeApps: AlternativeAppsService(),
			commandRunner: drawer, usageTracker: history)
		let item = try XCTUnwrap(router.results.first)
		var edited = ""
		sidebar.executePrimary(item: item, editShell: {
			edited = "!" + ShellCommandService.historyCommand(for: $0)
		}, dismissPanel: { XCTFail("Editing should keep the launcher open") })
		XCTAssertEqual(edited, "!ls ")
		XCTAssertFalse(drawer.isRunning)
		XCTAssertFalse(drawer.isDrawerVisible)
		XCTAssertEqual(ShellCommandService.historyCommand(for: "my tool"), "'my tool' ")
	}

	func testProcessCPURequiresConsecutiveReadingsForTheSameInstance() {
		let first = ProcessIdentity(pid: 42, seconds: 100, microseconds: 1)
		let replacement = ProcessIdentity(pid: 42, seconds: 100, microseconds: 2)
		func reading(_ identity: ProcessIdentity, cpu: UInt64?, time: UInt64) -> ProcessSnapshot {
			ProcessSnapshot(identity: identity, parent: 1, owner: "100", name: "tool", path: nil,
				pathRestricted: true, residentBytes: nil, cpuTime: cpu, readingsRestricted: cpu == nil, sampledAt: time)
		}
		let previous = reading(first, cpu: 10, time: 100)
		let current = reading(first, cpu: 50, time: 200)
		XCTAssertEqual(ProcessSnapshot.cpuPercent(previous: previous, current: current), 40)
		XCTAssertNil(ProcessSnapshot.cpuPercent(previous: previous, current: reading(replacement, cpu: 50, time: 200)))
		XCTAssertNil(ProcessSnapshot.cpuPercent(previous: previous, current: reading(first, cpu: 5, time: 200)))
		let restricted = reading(first, cpu: nil, time: 200)
		XCTAssertNil(ProcessSnapshot.cpuPercent(previous: previous, current: restricted))
		XCTAssertTrue(restricted.details.contains("Executable Restricted"))
		XCTAssertTrue(restricted.details.contains("RSS Restricted"))
		XCTAssertEqual(previous.id, current.id)
		XCTAssertNotEqual(previous.id, reading(replacement, cpu: 50, time: 200).id)

		func row(_ snapshot: ProcessSnapshot) -> LauncherItem {
			LauncherItem(id: snapshot.id, kind: .systemProcess(snapshot), title: snapshot.name,
				subtitle: snapshot.readings, url: nil, uti: nil, score: 0, icon: NSImage())
		}
		let replacementRow = row(reading(replacement, cpu: 50, time: 200))
		XCTAssertEqual(LauncherView.resultIndex(for: previous.id, in: [replacementRow, row(current)]), 1)
		XCTAssertNil(LauncherView.resultIndex(for: previous.id, in: [replacementRow]))
	}

	func testLiveProcessSamplingIncludesCurrentExecutable() async throws {
		let pid = ProcessInfo.processInfo.processIdentifier
		let firstTable = await ProcessSnapshot.sample(previous: [:])
		let first = try XCTUnwrap(firstTable?[pid])
		XCTAssertEqual(first.identity, ProcessIdentity.read(pid))
		XCTAssertNotNil(first.path)
		XCTAssertGreaterThan(first.residentBytes ?? 0, 0)
		XCTAssertNil(first.cpuPercent)
		let secondTable = await ProcessSnapshot.sample(previous: [first.identity: first])
		let second = try XCTUnwrap(secondTable?[pid])
		XCTAssertEqual(second.id, first.id)
		XCTAssertNotNil(second.cpuPercent)
	}

	private func temporaryDirectory() throws -> URL {
		let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
		try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
		return url
	}
}
