import Carbon
import Foundation
import UniformTypeIdentifiers
import XCTest
@testable import RiffRaff

@MainActor
final class RiffRaffTests: XCTestCase {
	func testGlobalHotkeyRecordingAcceptsStandaloneFunctionKeys() throws {
		let f4 = try XCTUnwrap(HotKeyShortcut.recording(keyCode: UInt32(kVK_F4), flags: []))
		XCTAssertEqual(f4.modifiers, 0)
		XCTAssertEqual(f4.displayString, "F4")
		XCTAssertEqual(HotKeyShortcut.recording(keyCode: UInt32(kVK_F4), flags: .function), f4)
		XCTAssertEqual(HotKeyShortcut.recording(keyCode: UInt32(kVK_F20), flags: [])?.displayString, "F20")
		XCTAssertEqual(HotKeyShortcut.recording(keyCode: UInt32(kVK_F4), flags: [.command, .function])?.displayString, "⌘ F4")
		XCTAssertEqual(try JSONDecoder().decode(HotKeyShortcut.self, from: JSONEncoder().encode(f4)), f4)
		XCTAssertNil(HotKeyShortcut.recording(keyCode: UInt32(kVK_ANSI_A), flags: []))
		XCTAssertNil(HotKeyShortcut.recording(keyCode: UInt32(kVK_Space), flags: []))
		XCTAssertEqual(HotKeyShortcut.recording(keyCode: UInt32(kVK_Space), flags: .option), .defaultHotKey)
	}

	func testFuzzyMatcherOrdering() {
		let exact = FuzzyMatcher.score(query: "Safari", candidate: "Safari")
		let prefix = FuzzyMatcher.score(query: "Saf", candidate: "Safari")
		let boundary = FuzzyMatcher.score(query: "rr", candidate: "RiffRaff")
		let subseq = FuzzyMatcher.score(query: "sfi", candidate: "Safari")
		let miss = FuzzyMatcher.score(query: "xyz", candidate: "Safari")

		XCTAssertNotNil(exact)
		XCTAssertNotNil(prefix)
		XCTAssertNotNil(boundary)
		XCTAssertNotNil(subseq)
		XCTAssertNil(miss)

		XCTAssertGreaterThan(exact!, prefix!)
		XCTAssertGreaterThan(prefix!, subseq!)

		let acronym = FuzzyMatcher.score(query: "vsc", candidate: "Visual Studio Code")
		let nonAcronymSubseq = FuzzyMatcher.score(query: "vsc", candidate: "Vesper Config")
		XCTAssertNotNil(acronym)
		XCTAssertNotNil(nonAcronymSubseq)
		XCTAssertGreaterThan(acronym!, nonAcronymSubseq!)
	}

	func testBundleAliasExtraction() {
		let info: [String: Any] = [
			"CFBundleName": "Code",
			"CFBundleIdentifier": "com.microsoft.VSCode",
			"CFBundleURLTypes": [
				["CFBundleURLSchemes": ["vscode", "https"]]
			]
		]
		let aliases = SpotlightSearchService.extractBundleAliases(infoDictionary: info)
		XCTAssertTrue(aliases.contains("Code"))
		XCTAssertTrue(aliases.contains("VSCode"))
		XCTAssertTrue(aliases.contains("vscode"))
		XCTAssertFalse(aliases.contains("https"))

		let genericBundleInfo: [String: Any] = [
			"CFBundleName": "Insomnia",
			"CFBundleIdentifier": "com.insomnia.app",
			"CFBundleURLTypes": [
				["CFBundleURLSchemes": ["http", "app", "insomnia"]]
			]
		]
		let genericAliases = SpotlightSearchService.extractBundleAliases(infoDictionary: genericBundleInfo)
		XCTAssertFalse(genericAliases.contains("app"))
		XCTAssertFalse(genericAliases.contains("http"))
		XCTAssertTrue(genericAliases.contains("insomnia"))
	}

	func testMultiWordAppMatchingAndRanking() throws {
		// Whole-word prefix beats partial prefix on single-word apps.
		let appStore = try XCTUnwrap(FuzzyMatcher.score(query: "app", candidate: "App Store"))
		let apps = try XCTUnwrap(FuzzyMatcher.score(query: "app", candidate: "Apps"))
		let applications = try XCTUnwrap(FuzzyMatcher.score(query: "app", candidate: "Applications"))
		XCTAssertGreaterThan(appStore, apps)
		XCTAssertGreaterThan(apps, applications)
		XCTAssertEqual(FuzzyMatcher.matchClass(for: appStore), 2)

		// Multi-word token queries (in-order and out-of-order) match strongly as class 2.
		let actMon = try XCTUnwrap(FuzzyMatcher.score(query: "act mon", candidate: "Activity Monitor"))
		let visCode = try XCTUnwrap(FuzzyMatcher.score(query: "vis code", candidate: "Visual Studio Code"))
		let reversed = try XCTUnwrap(FuzzyMatcher.score(query: "store app", candidate: "App Store"))
		XCTAssertEqual(FuzzyMatcher.matchClass(for: actMon), 2)
		XCTAssertEqual(FuzzyMatcher.matchClass(for: visCode), 2)
		XCTAssertEqual(FuzzyMatcher.matchClass(for: reversed), 2)
		XCTAssertFalse(FuzzyMatcher.isAcronym(actMon))
		XCTAssertGreaterThan(actMon, reversed)

		// Joined multi-word queries match strongly as class 2.
		let joinedExact = try XCTUnwrap(FuzzyMatcher.score(query: "appstore", candidate: "App Store"))
		let joinedPrefix = try XCTUnwrap(FuzzyMatcher.score(query: "diskutil", candidate: "Disk Utility"))
		XCTAssertEqual(FuzzyMatcher.matchClass(for: joinedExact), 2)
		XCTAssertEqual(FuzzyMatcher.matchClass(for: joinedPrefix), 2)
		XCTAssertGreaterThan(joinedExact, joinedPrefix)

		// Whole non-first word matches (3+ chars) match as class 2 so they rank ahead of web search.
		let secondWord = try XCTUnwrap(FuzzyMatcher.score(query: "store", candidate: "App Store"))
		let monitorWord = try XCTUnwrap(FuzzyMatcher.score(query: "monitor", candidate: "Activity Monitor"))
		XCTAssertEqual(FuzzyMatcher.matchClass(for: secondWord), 2)
		XCTAssertEqual(FuzzyMatcher.matchClass(for: monitorWord), 2)
		XCTAssertFalse(FuzzyMatcher.isAcronym(secondWord))

		// Ranking "app" surfaces App Store first and avoids a noisy AppStore alias label.
		let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
		try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let tracker = UsageTracker(historyFileURL: tempDir.appendingPathComponent("history.json"))

		let entries = [
			SpotlightSearchService.AppEntry(
				url: URL(fileURLWithPath: "/System/Applications/App Store.app"),
				name: "App Store",
				aliases: ["AppStore"],
				icon: NSImage()
			),
			SpotlightSearchService.AppEntry(
				url: URL(fileURLWithPath: "/System/Applications/Apps.app"),
				name: "Apps",
				aliases: [],
				icon: NSImage()
			),
			SpotlightSearchService.AppEntry(
				url: URL(fileURLWithPath: "/Applications/Insomnia.app"),
				name: "Insomnia",
				aliases: SpotlightSearchService.extractBundleAliases(infoDictionary: [
					"CFBundleIdentifier": "com.insomnia.app"
				]),
				icon: NSImage()
			)
		]

		let ranked = SpotlightSearchService.rankApplications(entries, steamGames: [], query: "app", usageTracker: tracker, limit: 12)
		XCTAssertEqual(ranked.map(\.title), ["App Store", "Apps"])
		XCTAssertFalse(ranked[0].subtitle.contains("Alias:"))
	}

	func testKeywordExpansionAndArguments() {
		let rule = KeywordRule(
			keyword: "g",
			title: "Search Google",
			actionKind: .urlTemplate,
			template: "https://www.google.com/search?q={query}",
			browserBundleID: "org.mozilla.firefox",
			arguments: ["--new-window", "{url}"]
		)

		let expanded = rule.expandedTarget(rawQuery: "swift & macos")
		XCTAssertEqual(expanded, "https://www.google.com/search?q=swift%20%26%20macos")

		let args = rule.resolvedArguments(target: expanded, rawQuery: "swift & macos")
		XCTAssertEqual(args, ["--new-window", "https://www.google.com/search?q=swift%20%26%20macos"])
	}

	func testQueryRouterClassification() {
		let rules = RiffRaffConfig.defaultConfig.keywords

		XCTAssertEqual(QueryRouter.classifyMode(query: "   ", keywords: rules), .empty)
		XCTAssertEqual(QueryRouter.classifyMode(query: "Safari", keywords: rules), .search)

		if case .keyword(let matched, let arg) = QueryRouter.classifyMode(query: "g swift launcher", keywords: rules) {
			XCTAssertEqual(matched.keyword, "g")
			XCTAssertEqual(arg, "swift launcher")
		} else {
			XCTFail("Expected keyword mode")
		}

		if case .keyword(let matched, let arg) = QueryRouter.classifyMode(query: "d privacy", keywords: rules) {
			XCTAssertEqual(matched.keyword, "d")
			XCTAssertEqual(arg, "privacy")
		} else {
			XCTFail("Expected DuckDuckGo keyword mode")
		}

		if case .path(let dirURL, let prefix) = QueryRouter.classifyMode(query: "/Applications/Saf", keywords: rules) {
			XCTAssertEqual(dirURL.path, "/Applications")
			XCTAssertEqual(prefix, "Saf")
		} else {
			XCTFail("Expected path mode")
		}
	}

	func testPathBrowserResolutionAndTabCompletion() throws {
		let fm = FileManager.default
		let tempRoot = fm.temporaryDirectory.appendingPathComponent("RiffRaffPathTest-\(UUID().uuidString)", isDirectory: true)
		try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
		defer { try? fm.removeItem(at: tempRoot) }

		let alphaDir = tempRoot.appendingPathComponent("AlphaProject", isDirectory: true)
		let alphaOther = tempRoot.appendingPathComponent("AlphaNotes", isDirectory: true)
		let fileURL = tempRoot.appendingPathComponent("readme.md")
		try fm.createDirectory(at: alphaDir, withIntermediateDirectories: true)
		try fm.createDirectory(at: alphaOther, withIntermediateDirectories: true)
		try Data("hi".utf8).write(to: fileURL)

		let resolved = PathBrowserService.resolvePartialPath(tempRoot.path + "/Alp", fileManager: fm)
		XCTAssertEqual(resolved.directoryURL.standardizedFileURL, tempRoot.standardizedFileURL)
		XCTAssertEqual(resolved.filterPrefix, "Alp")

		let completedPrefix = PathBrowserService.tabComplete(
			currentInput: tempRoot.path + "/A",
			selectedItem: nil,
			fileManager: fm
		)
		XCTAssertEqual(completedPrefix, tempRoot.standardizedFileURL.path + "/Alpha")

		let singleComplete = PathBrowserService.tabComplete(
			currentInput: tempRoot.path + "/AlphaP",
			selectedItem: nil,
			fileManager: fm
		)
		XCTAssertEqual(singleComplete, alphaDir.standardizedFileURL.path + "/")
	}

	func testDirectorySummaryMediaComposition() throws {
		let fm = FileManager.default
		let tempRoot = fm.temporaryDirectory.appendingPathComponent("RiffRaffSummaryTest-\(UUID().uuidString)", isDirectory: true)
		let subDir = tempRoot.appendingPathComponent("assets", isDirectory: true)
		try fm.createDirectory(at: subDir, withIntermediateDirectories: true)
		defer { try? fm.removeItem(at: tempRoot) }

		try Data(repeating: 0x41, count: 600).write(to: tempRoot.appendingPathComponent("main.swift"))
		try Data(repeating: 0x42, count: 300).write(to: subDir.appendingPathComponent("logo.png"))
		try Data(repeating: 0x43, count: 100).write(to: tempRoot.appendingPathComponent("notes.pdf"))

		let summary = DirectorySummaryService.computeSummary(for: tempRoot)
		XCTAssertEqual(summary.totalBytes, 1000)
		XCTAssertEqual(summary.fileCount, 3)
		XCTAssertEqual(summary.subdirectoryCount, 1)
		XCTAssertEqual(summary.breakdown.first?.category, .codeAndText)
		XCTAssertEqual(summary.breakdown.first?.bytes, 600)
		XCTAssertTrue(summary.breakdown.contains { $0.category == .images && $0.bytes == 300 })
		XCTAssertTrue(summary.breakdown.contains { $0.category == .documents && $0.bytes == 100 })
	}

	func testDirectoryCommandMarkerMatching() throws {
		let fm = FileManager.default
		let tempRoot = fm.temporaryDirectory.appendingPathComponent("RiffRaffCmdTest-\(UUID().uuidString)", isDirectory: true)
		try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
		defer { try? fm.removeItem(at: tempRoot) }

		try Data("build: go\n".utf8).write(to: tempRoot.appendingPathComponent("fiat"))
		try Data("module example\n".utf8).write(to: tempRoot.appendingPathComponent("go.mod"))

		let runner = CommandRunnerService()
		let matched = runner.matchingCommands(for: tempRoot, rules: RiffRaffConfig.defaultConfig.directoryCommands, fileManager: fm)
		let names = matched.map(\.name)

		XCTAssertTrue(names.contains("Build with Creo"))
		XCTAssertTrue(names.contains("Go Build"))
		XCTAssertFalse(names.contains("Cargo Build"))
	}

	func testMehDirectoryCommandPresets() throws {
		let fm = FileManager.default
		let runner = CommandRunnerService()
		let rules = RiffRaffConfig.defaultConfig.directoryCommands

		// 1. Folder containing only .meh files matches Meh Build & Meh Install, not Meh Tidy.
		let mehOnlyDir = fm.temporaryDirectory.appendingPathComponent("RiffRaffMehOnly-\(UUID().uuidString)", isDirectory: true)
		try fm.createDirectory(at: mehOnlyDir, withIntermediateDirectories: true)
		defer { try? fm.removeItem(at: mehOnlyDir) }
		try Data("fn main() {}\n".utf8).write(to: mehOnlyDir.appendingPathComponent("main.meh"))

		let mehOnlyNames = runner.matchingCommands(for: mehOnlyDir, rules: rules, fileManager: fm).map(\.name)
		XCTAssertTrue(mehOnlyNames.contains("Meh Build"))
		XCTAssertTrue(mehOnlyNames.contains("Meh Install"))
		XCTAssertFalse(mehOnlyNames.contains("Meh Tidy"))

		// 2. Folder containing mehkfile + a .mod file matches Meh Tidy as well.
		let mehkModDir = fm.temporaryDirectory.appendingPathComponent("RiffRaffMehkMod-\(UUID().uuidString)", isDirectory: true)
		try fm.createDirectory(at: mehkModDir, withIntermediateDirectories: true)
		defer { try? fm.removeItem(at: mehkModDir) }
		try Data().write(to: mehkModDir.appendingPathComponent("mehkfile"))
		try Data().write(to: mehkModDir.appendingPathComponent("meh.mod"))

		let mehkModNames = runner.matchingCommands(for: mehkModDir, rules: rules, fileManager: fm).map(\.name)
		XCTAssertTrue(mehkModNames.contains("Meh Build"))
		XCTAssertTrue(mehkModNames.contains("Meh Install"))
		XCTAssertTrue(mehkModNames.contains("Meh Tidy"))

		// 3. Legacy DirectoryCommandRule JSON without requireAllMarkers decodes with false.
		let legacyJSON = """
		{
			"id": "\(UUID().uuidString)",
			"name": "Legacy",
			"markerFiles": ["Makefile"],
			"command": "make",
			"runInTerminal": false
		}
		"""
		let decoded = try JSONDecoder().decode(DirectoryCommandRule.self, from: Data(legacyJSON.utf8))
		XCTAssertFalse(decoded.requireAllMarkers)
	}

	func testDirectoryCommandMarkerEdgeCases() throws {
		let fm = FileManager.default
		let tempRoot = fm.temporaryDirectory.appendingPathComponent("RiffRaffMarkerEdge-\(UUID().uuidString)", isDirectory: true)
		try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
		defer { try? fm.removeItem(at: tempRoot) }

		// 1. Hidden files with matching extensions (.foo.meh) must not match *.meh.
		try Data().write(to: tempRoot.appendingPathComponent(".foo.meh"))
		let wildcardMehRule = DirectoryCommandRule(name: "Meh", markerFiles: ["*.meh"], command: "mehc build .")
		XCTAssertFalse(wildcardMehRule.matchesDirectory(at: tempRoot, fileManager: fm))

		// 2. Subdirectories with matching extensions (foo.mod/) must not match *.mod.
		try fm.createDirectory(at: tempRoot.appendingPathComponent("foo.mod"), withIntermediateDirectories: true)
		let wildcardModRule = DirectoryCommandRule(name: "Mod", markerFiles: ["*.mod"], command: "mehc tidy .")
		XCTAssertFalse(wildcardModRule.matchesDirectory(at: tempRoot, fileManager: fm))

		// 3. Non-wildcard ".meh" matches only a literal file named ".meh", not "main.meh".
		let literalDotMehRule = DirectoryCommandRule(name: "Literal", markerFiles: [".meh"], command: "echo ok")
		try Data().write(to: tempRoot.appendingPathComponent("main.meh"))
		XCTAssertFalse(literalDotMehRule.matchesDirectory(at: tempRoot, fileManager: fm))

		try Data().write(to: tempRoot.appendingPathComponent(".meh"))
		XCTAssertTrue(literalDotMehRule.matchesDirectory(at: tempRoot, fileManager: fm))
	}

	func testConfigStoreRoundTrip() throws {
		let fm = FileManager.default
		let tempRoot = fm.temporaryDirectory.appendingPathComponent("RiffRaffConfigTest-\(UUID().uuidString)", isDirectory: true)
		try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
		defer { try? fm.removeItem(at: tempRoot) }

		let configURL = tempRoot.appendingPathComponent("config.json")
		let store = ConfigStore(configFileURL: configURL)
		store.config.maxResults = 18
		store.save()

		let reloaded = ConfigStore(configFileURL: configURL)
		XCTAssertEqual(reloaded.config.maxResults, 18)
		XCTAssertEqual(reloaded.config.keywords.count, RiffRaffConfig.defaultConfig.keywords.count)
	}

	func testMathEvaluator() {
		let enUS = Locale(identifier: "en_US")
		let nbNO = Locale(identifier: "nb_NO")

		XCTAssertEqual(MathEvaluator.evaluate("24 * 17", locale: enUS), "408")
		XCTAssertEqual(MathEvaluator.evaluate("= (10 + 5) / 3", locale: enUS), "5")
		XCTAssertEqual(MathEvaluator.evaluate("2^10", locale: enUS), "1024")
		XCTAssertEqual(MathEvaluator.evaluate("sqrt(81) + 1", locale: enUS), "10")
		XCTAssertNil(MathEvaluator.evaluate("42", locale: enUS))
		XCTAssertNil(MathEvaluator.evaluate("10 / 0", locale: enUS))
		XCTAssertNil(MathEvaluator.evaluate("2 + (", locale: enUS))

		// Locale default decimal separator (strict mode)
		XCTAssertEqual(MathEvaluator.evaluate("1.5 + 2.25", locale: enUS), "3.75")
		XCTAssertEqual(MathEvaluator.evaluate(".5 * 4", locale: enUS), "2")
		XCTAssertNil(MathEvaluator.evaluate("1,5 + 2,25", locale: enUS))

		XCTAssertEqual(MathEvaluator.evaluate("1,5 + 2,25", locale: nbNO), "3,75")
		XCTAssertEqual(MathEvaluator.evaluate(",5 * 4", locale: nbNO), "2")
		XCTAssertNil(MathEvaluator.evaluate("1.5 + 2.25", locale: nbNO))

		// Opt-in intelligent dual-separator mode
		XCTAssertEqual(MathEvaluator.evaluate("1,5 + 2.25", locale: enUS, allowBothDecimalSeparators: true), "3.75")
		XCTAssertEqual(MathEvaluator.evaluate("1,5 + 2.25", locale: nbNO, allowBothDecimalSeparators: true), "3,75")
		XCTAssertEqual(MathEvaluator.evaluate("1,234.56 + 0.44", locale: enUS, allowBothDecimalSeparators: true), "1235")
		XCTAssertEqual(MathEvaluator.evaluate("1.234,56 + 0,44", locale: nbNO, allowBothDecimalSeparators: true), "1235")
		XCTAssertEqual(MathEvaluator.evaluate("1,000,000 + 500", locale: enUS, allowBothDecimalSeparators: true), "1000500")
		XCTAssertEqual(MathEvaluator.evaluate("1.000.000 + 500", locale: nbNO, allowBothDecimalSeparators: true), "1000500")
		XCTAssertNil(MathEvaluator.evaluate("1.2.3 + 1", locale: enUS, allowBothDecimalSeparators: true))
		XCTAssertNil(MathEvaluator.evaluate("1,23.45 + 1", locale: enUS, allowBothDecimalSeparators: true))
		XCTAssertNil(MathEvaluator.evaluate("1.23,45 + 1", locale: nbNO, allowBothDecimalSeparators: true))
		XCTAssertNil(MathEvaluator.evaluate("1,234.56.78 + 1", locale: enUS, allowBothDecimalSeparators: true))

		// Space / NBSP / narrow NBSP thousands separators and trailing '='
		XCTAssertEqual(MathEvaluator.evaluate("1 000 + 500", locale: nbNO), "1500")
		XCTAssertEqual(MathEvaluator.evaluate("1\u{00A0}234,56 + 0,44", locale: nbNO), "1235")
		XCTAssertEqual(MathEvaluator.evaluate("1\u{202F}234\u{202F}567,5 + 0,5", locale: nbNO), "1234568")
		XCTAssertEqual(MathEvaluator.evaluate("1 234.56 + 0.44", locale: enUS), "1235")
		XCTAssertEqual(MathEvaluator.evaluate("1\u{00A0}234,5 + 1.5", locale: enUS, allowBothDecimalSeparators: true), "1236")
		XCTAssertNil(MathEvaluator.evaluate("1 23 + 1", locale: nbNO))
		XCTAssertNil(MathEvaluator.evaluate("1 2345 + 1", locale: nbNO))
		XCTAssertNil(MathEvaluator.evaluate("1234 567 + 1", locale: nbNO))
		XCTAssertEqual(MathEvaluator.evaluate("12 + 34=", locale: enUS), "46")
		XCTAssertNil(MathEvaluator.evaluate("=", locale: enUS))
	}

	func testConfigDecodeDefaultsStayAlignedWithMemberwiseInit() throws {
		let decoded = try JSONDecoder().decode(RiffRaffConfig.self, from: Data("{}".utf8))
		let defaults = RiffRaffConfig.defaultConfig
		XCTAssertEqual(decoded.hotKey, defaults.hotKey)
		XCTAssertEqual(decoded.maxResults, defaults.maxResults)
		XCTAssertEqual(decoded.applicationDirectories, defaults.applicationDirectories)
		XCTAssertEqual(decoded.clipboardHistoryEnabled, defaults.clipboardHistoryEnabled)
		XCTAssertEqual(decoded.clipboardHistoryLimit, defaults.clipboardHistoryLimit)
		XCTAssertEqual(decoded.clipboardKeyword, defaults.clipboardKeyword)
		XCTAssertEqual(decoded.includeSteamGames, defaults.includeSteamGames)
		XCTAssertEqual(decoded.excludedPathPatterns, defaults.excludedPathPatterns)
		XCTAssertEqual(decoded.useCustomCommandPath, defaults.useCustomCommandPath)
		XCTAssertEqual(decoded.customCommandPathDirectories, defaults.customCommandPathDirectories)
		XCTAssertEqual(decoded.shellWorkingDirectory, defaults.shellWorkingDirectory)
		XCTAssertEqual(decoded.pathCompletionMode, defaults.pathCompletionMode)
		XCTAssertEqual(decoded.uiScalePercent, defaults.uiScalePercent)
		XCTAssertEqual(decoded.searchFieldScalePercent, defaults.searchFieldScalePercent)
		XCTAssertEqual(decoded.confirmAppQuit, defaults.confirmAppQuit)
		XCTAssertEqual(decoded.confirmAppForceQuit, defaults.confirmAppForceQuit)
		XCTAssertEqual(decoded.inputHistoryLimit, defaults.inputHistoryLimit)
		XCTAssertEqual(decoded.calculatorAllowBothDecimalSeparators, defaults.calculatorAllowBothDecimalSeparators)

		var modified = defaults
		modified.calculatorAllowBothDecimalSeparators = true
		let roundTripped = try JSONDecoder().decode(RiffRaffConfig.self, from: JSONEncoder().encode(modified))
		XCTAssertTrue(roundTripped.calculatorAllowBothDecimalSeparators)
	}

	func testCalculatorConfigDefaultAndQueryRouterEvaluation() throws {
		XCTAssertFalse(RiffRaffConfig.defaultConfig.calculatorAllowBothDecimalSeparators)

		let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("RiffRaffCalc-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let configStore = ConfigStore(configFileURL: tempDir.appendingPathComponent("config.json"))
		let usageTracker = UsageTracker(historyFileURL: tempDir.appendingPathComponent("history.json"))
		let enUS = Locale(identifier: "en_US")
		let router = QueryRouter(
			configStore: configStore,
			usageTracker: usageTracker,
			spotlightService: SpotlightSearchService(applicationDirectories: [], includeSteamGames: false, scanSynchronously: true),
			pathBrowser: PathBrowserService(usageTracker: usageTracker),
			locale: enUS
		)

		router.query = "12 + 34"
		XCTAssertEqual(router.evaluateCalculation(), "46")
		XCTAssertEqual(router.results.first?.kind, .utility(.calculator(expression: "12 + 34", result: "46")))

		router.query = "1,5 + 2.5"
		XCTAssertNil(router.evaluateCalculation())

		configStore.config.calculatorAllowBothDecimalSeparators = true
		router.refresh()
		XCTAssertEqual(router.evaluateCalculation(), "4")
		XCTAssertEqual(router.results.first?.kind, .utility(.calculator(expression: "1,5 + 2.5", result: "4")))

		let nbNO = Locale(identifier: "nb_NO")
		let norwegianRouter = QueryRouter(
			configStore: configStore,
			usageTracker: usageTracker,
			spotlightService: SpotlightSearchService(applicationDirectories: [], includeSteamGames: false, scanSynchronously: true),
			pathBrowser: PathBrowserService(usageTracker: usageTracker),
			locale: nbNO
		)
		configStore.config.calculatorAllowBothDecimalSeparators = false
		norwegianRouter.query = "1,5 + 2,25"
		XCTAssertEqual(norwegianRouter.evaluateCalculation(), "3,75")
		XCTAssertEqual(norwegianRouter.results.first?.kind, .utility(.calculator(expression: "1,5 + 2,25", result: "3,75")))

		router.query = "!echo 1+1"
		XCTAssertNil(router.evaluateCalculation(locale: enUS))

		// Typing a leading '=' (empty field, cursor at start, leading whitespace, or active selection) must not evaluate
		XCTAssertFalse(SearchField.shouldEvaluateOnEquals(text: "", selectedRange: NSRange(location: 0, length: 0)))
		XCTAssertFalse(SearchField.shouldEvaluateOnEquals(text: "2 + 2", selectedRange: NSRange(location: 0, length: 0)))
		XCTAssertFalse(SearchField.shouldEvaluateOnEquals(text: "  2 + 2", selectedRange: NSRange(location: 2, length: 0)))
		XCTAssertFalse(SearchField.shouldEvaluateOnEquals(text: "2 + 2", selectedRange: NSRange(location: 0, length: 5)))
		XCTAssertTrue(SearchField.shouldEvaluateOnEquals(text: "2 + 2", selectedRange: NSRange(location: 5, length: 0)))
		XCTAssertTrue(SearchField.shouldEvaluateOnEquals(text: "= 2 + 2", selectedRange: NSRange(location: 7, length: 0)))
	}

	func testCommandOutputSanitization() {
		let raw = "\u{1B}[32mOK\u{1B}[0m: built\r\nDone\r"
		let cleaned = CommandRunnerService.sanitizeTerminalOutput(raw)
		XCTAssertEqual(cleaned, "OK: built\nDone\n")
	}

	func testSpotlightMultiWordPredicate() {
		let predicate = SpotlightSearchService.buildSpotlightFilePredicate(for: "project report")
		let format = predicate.predicateFormat
		XCTAssertTrue(format.contains("*project*"))
		XCTAssertTrue(format.contains("*report*"))
		XCTAssertTrue(format.contains("AND"))
	}

	func testClipboardHistoryDeduplicationLimitAndPrivacy() throws {
		let fm = FileManager.default
		let tempRoot = fm.temporaryDirectory.appendingPathComponent("RiffRaffClipTest-\(UUID().uuidString)", isDirectory: true)
		try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
		defer { try? fm.removeItem(at: tempRoot) }

		let clipURL = tempRoot.appendingPathComponent("clipboard.json")
		let service = ClipboardHistoryService(historyFileURL: clipURL)
		service.stopMonitoring()
		service.configure(enabled: true, limit: 2)
		service.stopMonitoring()

		service.record(text: "first", sourceApp: "Notes")
		service.record(text: "second", sourceApp: "Terminal")
		service.record(text: "first", sourceApp: "Safari")
		XCTAssertEqual(service.entries.map(\.text), ["first", "second"])

		service.record(text: "third", sourceApp: "Xcode")
		XCTAssertEqual(service.entries.map(\.text), ["third", "first"])

		XCTAssertTrue(ClipboardHistoryService.shouldIgnore(pasteboardTypeIdentifiers: ["org.nspasteboard.ConcealedType"]))
		XCTAssertTrue(ClipboardHistoryService.shouldIgnore(pasteboardTypeIdentifiers: ["org.nspasteboard.TransientType"]))
		XCTAssertFalse(ClipboardHistoryService.shouldIgnore(pasteboardTypeIdentifiers: ["public.utf8-plain-text"]))
	}

	func testPathExclusionMatcher() {
		let patterns = RiffRaffConfig.defaultExcludedPathPatterns
		XCTAssertTrue(PathExclusionMatcher.matches(path: "/Users/test/Library/Developer/Xcode/DerivedData/App/Build/Products/Debug/App.app", patterns: patterns))
		XCTAssertTrue(PathExclusionMatcher.matches(path: "/Users/test/src/Foo/Build/Products/Debug/Foo.app", patterns: patterns))
		XCTAssertFalse(PathExclusionMatcher.matches(path: "/Applications/Visual Studio Code.app", patterns: patterns))
	}

	func testSteamLibraryVDFAndACFParsing() {
		let vdf = """
		"libraryfolders"
		{
			"0"
			{
				"path"		"/Users/test/Library/Application Support/Steam"
			}
			"1"
			{
				"path"		"/Volumes/GamesSSD/SteamLibrary"
			}
		}
		"""
		let paths = SteamLibraryService.parseLibraryFoldersVDF(vdf)
		XCTAssertEqual(paths, [
			"/Users/test/Library/Application Support/Steam",
			"/Volumes/GamesSSD/SteamLibrary"
		])

		let acf = """
		"AppState"
		{
			"appid"		"620"
			"name"		"Portal 2"
			"installdir"		"Portal 2"
		}
		"""
		let parsed = SteamLibraryService.parseAppManifestACF(acf)
		XCTAssertEqual(parsed?.appID, "620")
		XCTAssertEqual(parsed?.name, "Portal 2")
		XCTAssertEqual(parsed?.installDir, "Portal 2")
	}

	func testWorkflowPlaceholderSubstitution() {
		let fileURL = URL(fileURLWithPath: "/Users/test/src/demo/main.swift")
		let dirURL = URL(fileURLWithPath: "/Users/test/src/demo")
		let expanded = WorkflowRunnerService.substitutePlaceholders(
			"echo {name} in {dir} ({path}) prev={prev} arg={query}",
			targetURL: fileURL,
			directoryURL: dirURL,
			queryArgument: "hello",
			previousOutput: "42"
		)
		XCTAssertEqual(expanded, "echo main.swift in /Users/test/src/demo (/Users/test/src/demo/main.swift) prev=42 arg=hello")
	}

	func testLegacyConfigDecodingCompatibility() throws {
		let legacyJSON = """
		{
			"hotKey": { "keyCode": 49, "modifiers": 2048 },
			"maxResults": 10,
			"applicationDirectories": ["/Applications"],
			"keywords": [],
			"directoryCommands": []
		}
		""".data(using: .utf8)!
		let decoded = try JSONDecoder().decode(RiffRaffConfig.self, from: legacyJSON)
		XCTAssertEqual(decoded.maxResults, 10)
		XCTAssertTrue(decoded.clipboardHistoryEnabled)
		XCTAssertEqual(decoded.clipboardKeyword, "cb")
		XCTAssertTrue(decoded.includeSteamGames)
		XCTAssertFalse(decoded.excludedPathPatterns.isEmpty)
		XCTAssertTrue(decoded.workflows.isEmpty)
		XCTAssertFalse(decoded.useCustomCommandPath)
		XCTAssertFalse(decoded.customCommandPathDirectories.isEmpty)
		XCTAssertEqual(decoded.shellWorkingDirectory, "~")
		XCTAssertEqual(decoded.uiScalePercent, 100)
		XCTAssertEqual(decoded.searchFieldScalePercent, 100)
		XCTAssertTrue(decoded.confirmAppQuit)
		XCTAssertTrue(decoded.confirmAppForceQuit)
	}

	func testUIScaleClampingAndFactor() {
		XCTAssertEqual(RiffRaffConfig.supportedUIScalePercents, [100, 125, 150, 175, 200, 225, 250])
		XCTAssertEqual(RiffRaffConfig.clampedUIScalePercent(50), 100)
		XCTAssertEqual(RiffRaffConfig.clampedUIScalePercent(125), 125)
		XCTAssertEqual(RiffRaffConfig.clampedUIScalePercent(140), 150)
		XCTAssertEqual(RiffRaffConfig.clampedUIScalePercent(300), 250)

		var config = RiffRaffConfig.defaultConfig
		config.uiScalePercent = 175
		config.searchFieldScalePercent = 225
		XCTAssertEqual(config.uiScaleFactor, 1.75, accuracy: 0.001)
		XCTAssertEqual(config.searchFieldScaleFactor, 2.25, accuracy: 0.001)
	}

	func testShellAndInternalQueryModeClassification() {
		XCTAssertEqual(QueryRouter.classifyMode(query: "!ls -la", keywords: []), .shellCommand(command: "ls -la"))
		XCTAssertEqual(QueryRouter.classifyMode(query: "  !", keywords: []), .shellCommand(command: ""))
		XCTAssertEqual(QueryRouter.classifyMode(query: "@quit", keywords: []), .internalCommand(query: "quit"))
		XCTAssertEqual(QueryRouter.classifyMode(query: "@help", keywords: []), .internalCommand(query: "help"))
		XCTAssertEqual(QueryRouter.classifyMode(query: "@", keywords: []), .internalCommand(query: ""))
	}

	func testCommandPathAndWorkingDirectoryResolution() throws {
		let fm = FileManager.default
		let tempRoot = fm.temporaryDirectory.appendingPathComponent("RiffRaffShellCfg-\(UUID().uuidString)", isDirectory: true)
		try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
		defer { try? fm.removeItem(at: tempRoot) }

		var config = RiffRaffConfig.defaultConfig
		XCTAssertNil(config.customCommandPathString())
		XCTAssertEqual(
			config.resolvedCommandPathDirectories(environment: ["PATH": "/usr/bin:/bin"]),
			["/usr/bin", "/bin"]
		)

		config.useCustomCommandPath = true
		config.customCommandPathDirectories = [tempRoot.path, tempRoot.path, "/usr/bin"]
		XCTAssertEqual(config.customCommandPathString(), "\(tempRoot.path):/usr/bin")

		XCTAssertEqual(config.resolvedShellWorkingDirectory(fileManager: fm), fm.homeDirectoryForCurrentUser)
		config.shellWorkingDirectory = tempRoot.path
		XCTAssertEqual(config.resolvedShellWorkingDirectory(fileManager: fm).standardizedFileURL, tempRoot.standardizedFileURL)
		config.shellWorkingDirectory = tempRoot.appendingPathComponent("does-not-exist").path
		XCTAssertEqual(config.resolvedShellWorkingDirectory(fileManager: fm), fm.homeDirectoryForCurrentUser)
	}

	func testShellCommandDiscoveryAndTabCompletion() throws {
		let fm = FileManager.default
		let tempBin = fm.temporaryDirectory.appendingPathComponent("RiffRaffBin-\(UUID().uuidString)", isDirectory: true)
		try fm.createDirectory(at: tempBin, withIntermediateDirectories: true)
		defer { try? fm.removeItem(at: tempBin) }

		let executables = ["mytool-alpha", "mytool-beta", "unique-cmd"]
		for name in executables {
			let url = tempBin.appendingPathComponent(name)
			try Data("#!/bin/sh\n".utf8).write(to: url)
			try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
		}
		// Non-executable file, hidden executable, and executable directory should be ignored.
		let nonExec = tempBin.appendingPathComponent("mytool-readme")
		try Data("hello".utf8).write(to: nonExec)
		try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: nonExec.path)

		let hiddenExec = tempBin.appendingPathComponent(".mytool-hidden")
		try Data("#!/bin/sh\n".utf8).write(to: hiddenExec)
		try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hiddenExec.path)

		let subDir = tempBin.appendingPathComponent("mytool-dir")
		try fm.createDirectory(at: subDir, withIntermediateDirectories: true)

		let found = ShellCommandService.availableExecutables(in: [tempBin.path], fileManager: fm)
		XCTAssertEqual(found, ["mytool-alpha", "mytool-beta", "unique-cmd"])

		// Unique match completes with trailing space.
		XCTAssertEqual(
			ShellCommandService.tabComplete(currentInput: "!uni", pathDirectories: [tempBin.path], fileManager: fm),
			"!unique-cmd "
		)

		// Multiple matches complete to longest common prefix.
		XCTAssertEqual(
			ShellCommandService.tabComplete(currentInput: "!my", pathDirectories: [tempBin.path], fileManager: fm),
			"!mytool-"
		)

		// No completion once arguments have started.
		XCTAssertNil(
			ShellCommandService.tabComplete(currentInput: "!uni arg", pathDirectories: [tempBin.path], fileManager: fm)
		)
	}

	func testMathEvaluatorPercentages() {
		let enUS = Locale(identifier: "en_US")
		let nbNO = Locale(identifier: "nb_NO")

		XCTAssertEqual(MathEvaluator.evaluate("5% of 105", locale: enUS), "5.25")
		XCTAssertEqual(MathEvaluator.evaluate("5 percent of 105", locale: enUS), "5.25")
		XCTAssertEqual(MathEvaluator.evaluate("2500-12%", locale: enUS), "2200")
		XCTAssertEqual(MathEvaluator.evaluate("2500 + 12%", locale: enUS), "2800")
		XCTAssertEqual(MathEvaluator.evaluate("20% off 150", locale: enUS), "120")
		XCTAssertEqual(MathEvaluator.evaluate("200 * 15%", locale: enUS), "30")
		XCTAssertEqual(MathEvaluator.evaluate("50 / 25%", locale: enUS), "200")
		XCTAssertEqual(MathEvaluator.evaluate("100 + 5% of 200", locale: enUS), "110")
		XCTAssertEqual(MathEvaluator.evaluate("= 5% of 105", locale: enUS), "5.25")
		// Binary modulo must remain intact.
		XCTAssertEqual(MathEvaluator.evaluate("10 % 3", locale: enUS), "1")
		// Locale decimal separator with percentage.
		XCTAssertEqual(MathEvaluator.evaluate("5,5% of 100", locale: nbNO), "5,5")
	}

	func testDateCalculatorNaturalAndCommands() throws {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
		let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 12)))
		let enUS = Locale(identifier: "en_US")

		let sept = try XCTUnwrap(DateCalculator.evaluateNaturalQuery("days since 21st September", now: now, calendar: calendar, locale: enUS))
		XCTAssertEqual(sept.numericText, "85")
		XCTAssertEqual(sept.title, "85 days")

		let april = try XCTUnwrap(DateCalculator.evaluateNaturalQuery("weeks since 12th of April", now: now, calendar: calendar, locale: enUS))
		XCTAssertEqual(april.numericText, "35.29")
		XCTAssertEqual(april.title, "35.29 weeks")

		let june2023 = try XCTUnwrap(DateCalculator.evaluateNaturalQuery("days since June 2 2023", now: now, calendar: calendar, locale: enUS))
		XCTAssertEqual(june2023.numericText, "1292")
		XCTAssertEqual(june2023.title, "1292 days")

		// Past date later in the calendar year rolls back to the previous year for "since".
		let xmasPast = try XCTUnwrap(DateCalculator.evaluateNaturalQuery("days since 25th December", now: now, calendar: calendar, locale: enUS))
		XCTAssertEqual(xmasPast.numericText, "355")

		// Future date earlier in the calendar year rolls forward to next year for "until".
		let aprilFuture = try XCTUnwrap(DateCalculator.evaluateNaturalQuery("days until 12th of April", now: now, calendar: calendar, locale: enUS))
		XCTAssertEqual(aprilFuture.numericText, "118")

		let between = try XCTUnwrap(DateCalculator.evaluateNaturalQuery("days between 2023-06-02 and 2026-12-15", now: now, calendar: calendar, locale: enUS))
		XCTAssertEqual(between.numericText, "1292")

		// @ commands for all units including cent/centuries, mill/millennia, and baktun.
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .days, argument: "2026-12-01", now: now, calendar: calendar, locale: enUS)?.numericText, "14")
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .weeks, argument: "since 2026-12-01", now: now, calendar: calendar, locale: enUS)?.numericText, "2")
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .months, argument: "since 2025-12-15", now: now, calendar: calendar, locale: enUS)?.numericText, "12")
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .years, argument: "since 2020-12-15", now: now, calendar: calendar, locale: enUS)?.numericText, "6")
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .centuries, argument: "1926-12-15", now: now, calendar: calendar, locale: enUS)?.title, "1 century")
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .millennia, argument: "1026-12-15", now: now, calendar: calendar, locale: enUS)?.title, "1 millennium")

		let oneBaktunAgo = try XCTUnwrap(calendar.date(byAdding: .day, value: -144_000, to: now))
		let comps = calendar.dateComponents([.year, .month, .day], from: oneBaktunAgo)
		let baktunDate = String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .baktun, argument: baktunDate, now: now, calendar: calendar, locale: enUS)?.title, "1 baktun")

		// Invalid calendar dates are rejected.
		XCTAssertNil(DateCalculator.evaluateNaturalQuery("days since February 30", now: now, calendar: calendar, locale: enUS))

		// Command aliases resolve properly.
		XCTAssertNotNil(DateCalculationQuery.items(command: "cent", argument: "1926-12-15", now: now, calendar: calendar, locale: enUS))
		XCTAssertNotNil(DateCalculationQuery.items(command: "centuries", argument: "1926-12-15", now: now, calendar: calendar, locale: enUS))
		XCTAssertNotNil(DateCalculationQuery.items(command: "mill", argument: "1026-12-15", now: now, calendar: calendar, locale: enUS))
		XCTAssertNotNil(DateCalculationQuery.items(command: "millennia", argument: "1026-12-15", now: now, calendar: calendar, locale: enUS))
		XCTAssertNotNil(DateCalculationQuery.items(command: "baktun", argument: baktunDate, now: now, calendar: calendar, locale: enUS))

		// Named holidays, moveable feasts, epochs, weekdays, leap day, and sub-day units (@hours/@minutes/@seconds).
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .days, argument: "until xmas", now: now, calendar: calendar, locale: enUS)?.numericText, "10")
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("days until christmas", now: now, calendar: calendar, locale: enUS)?.numericText, "10")
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .days, argument: "until new year", now: now, calendar: calendar, locale: enUS)?.numericText, "17")
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .days, argument: "until easter", now: now, calendar: calendar, locale: enUS)?.numericText, "103") // Easter 2027 is March 28
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .days, argument: "since halloween", now: now, calendar: calendar, locale: enUS)?.numericText, "45")
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .days, argument: "since unix epoch", now: now, calendar: calendar, locale: enUS)?.numericText, "20802")
		// 2026-12-15 is a Tuesday; Friday is 3 days ahead.
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .days, argument: "until friday", now: now, calendar: calendar, locale: enUS)?.numericText, "3")
		// Leap day in a non-leap year (2026) resolves to next leap year (2028-02-29) for "until".
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("days until 29th February", now: now, calendar: calendar, locale: enUS)?.numericText, "441")

		// Sub-day units with exact clock time (now = 2026-12-15 12:00:00 UTC).
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .hours, argument: "since midnight", now: now, calendar: calendar, locale: enUS)?.numericText, "12")
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .hours, argument: "until midnight", now: now, calendar: calendar, locale: enUS)?.numericText, "12")
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .hours, argument: "until xmas", now: now, calendar: calendar, locale: enUS)?.numericText, "228")
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .minutes, argument: "since midnight", now: now, calendar: calendar, locale: enUS)?.numericText, "720")
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .seconds, argument: "since midnight", now: now, calendar: calendar, locale: enUS)?.numericText, "43200")
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("hours until xmas", now: now, calendar: calendar, locale: enUS)?.numericText, "228")
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("minutes since midnight", now: now, calendar: calendar, locale: enUS)?.numericText, "720")
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("seconds until midnight", now: now, calendar: calendar, locale: enUS)?.numericText, "43200")

		// Remaining Mayan Long Count units (kin, uinal/winal, tun, katun, pictun).
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .kin, argument: "2026-12-01", now: now, calendar: calendar, locale: enUS)?.title, "14 kins")
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .uinal, argument: "2026-11-25", now: now, calendar: calendar, locale: enUS)?.title, "1 uinal")
		XCTAssertNotNil(DateCalculationQuery.items(command: "winal", argument: "2026-11-25", now: now, calendar: calendar, locale: enUS))
		let oneTunAgo = try XCTUnwrap(calendar.date(byAdding: .day, value: -360, to: now))
		let tunComps = calendar.dateComponents([.year, .month, .day], from: oneTunAgo)
		let tunDate = String(format: "%04d-%02d-%02d", tunComps.year ?? 0, tunComps.month ?? 0, tunComps.day ?? 0)
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .tun, argument: tunDate, now: now, calendar: calendar, locale: enUS)?.title, "1 tun")
		let oneKatunAgo = try XCTUnwrap(calendar.date(byAdding: .day, value: -7_200, to: now))
		let katunComps = calendar.dateComponents([.year, .month, .day], from: oneKatunAgo)
		let katunDate = String(format: "%04d-%02d-%02d", katunComps.year ?? 0, katunComps.month ?? 0, katunComps.day ?? 0)
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .katun, argument: katunDate, now: now, calendar: calendar, locale: enUS)?.title, "1 katun")
		XCTAssertNotNil(DateCalculationQuery.items(command: "pictun", argument: "2012-12-21", now: now, calendar: calendar, locale: enUS))

		// Timezone-relative calculations (now = 2026-12-15 15:00:00 UTC).
		let afternoonUTC = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 15, minute: 0)))
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .hours, argument: "since 12:00 UTC", now: afternoonUTC, calendar: calendar, locale: enUS)?.numericText, "3")
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("hours since 12:00 UTC", now: afternoonUTC, calendar: calendar, locale: enUS)?.numericText, "3")
		// Berlin is CET (UTC+1) in December, so 13:30 Berlin = 12:30 UTC (150 minutes before 15:00 UTC).
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .minutes, argument: "since 13:30 Berlin", now: afternoonUTC, calendar: calendar, locale: enUS)?.numericText, "150")
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .minutes, argument: "since 13:30 in Berlin", now: afternoonUTC, calendar: calendar, locale: enUS)?.numericText, "150")
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("minutes since 13:30 in Berlin", now: afternoonUTC, calendar: calendar, locale: enUS)?.numericText, "150")
		// New York is EST (UTC-5) in December, so 17:00 NY = 22:00 UTC (7 hours after 15:00 UTC).
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .hours, argument: "until 17:00 in New York", now: afternoonUTC, calendar: calendar, locale: enUS)?.numericText, "7")
		// 5pm UTC is 2 hours in the future at 15:00 UTC, so "since 5pm UTC" rolls back to yesterday (22 hours ago).
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .hours, argument: "since 5pm UTC", now: afternoonUTC, calendar: calendar, locale: enUS)?.numericText, "22")
		// Direct TimeZoneResolver checks.
		XCTAssertEqual(TimeZoneResolver.resolve("UTC+2")?.secondsFromGMT(), 7_200)
		XCTAssertEqual(TimeZoneResolver.resolve("GMT-05:30")?.secondsFromGMT(), -19_800)
		XCTAssertEqual(TimeZoneResolver.resolve("in Tokyo time")?.identifier, "Asia/Tokyo")
	}

	func testQueryRouterDateCalculations() throws {
		let store = ConfigStore()
		let usage = UsageTracker()
		let router = QueryRouter(
			configStore: store,
			usageTracker: usage,
			spotlightService: SpotlightSearchService(applicationDirectories: [], includeSteamGames: false),
			pathBrowser: PathBrowserService(usageTracker: usage),
			alternativeApps: AlternativeAppsService(),
			locale: Locale(identifier: "en_US")
		)

		router.query = "days since June 2 2023"
		XCTAssertEqual(router.results.first?.id, "util:date:natural:days since June 2 2023")
		XCTAssertNotNil(router.evaluateCalculation())

		router.query = "@baktun 2012-12-21"
		XCTAssertEqual(router.results.first?.id, "util:date:baktun:2012-12-21")
	}

	func testSiteFaviconServiceURLAndHTMLParsingAndCache() throws {
		let rule = KeywordRule(
			keyword: "d",
			title: "DuckDuckGo",
			actionKind: .urlTemplate,
			template: "https://duckduckgo.com/?q={query}"
		)
		XCTAssertEqual(SiteFaviconService.originURL(for: rule)?.absoluteString, "https://duckduckgo.com")

		let html = """
		<html><head>
		<link rel="apple-touch-icon" href="/apple-touch-icon.png">
		<link rel="shortcut icon" href="/static/favicon-32.png">
		<link rel="stylesheet" href="/style.css">
		</head></html>
		"""
		let hrefs = SiteFaviconService.extractIconHrefs(from: html)
		XCTAssertEqual(hrefs, ["/static/favicon-32.png", "/apple-touch-icon.png"])

		// Disk cache hit with network disabled.
		let fm = FileManager.default
		let tempDir = fm.temporaryDirectory.appendingPathComponent("RiffRaffFavicons-\(UUID().uuidString)", isDirectory: true)
		try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
		defer { try? fm.removeItem(at: tempDir) }

		let rep = try XCTUnwrap(NSBitmapImageRep(
			bitmapDataPlanes: nil,
			pixelsWide: 16,
			pixelsHigh: 16,
			bitsPerSample: 8,
			samplesPerPixel: 4,
			hasAlpha: true,
			isPlanar: false,
			colorSpaceName: .deviceRGB,
			bytesPerRow: 0,
			bitsPerPixel: 0
		))
		let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
		try png.write(to: tempDir.appendingPathComponent("duckduckgo.com.png"))

		let service = SiteFaviconService(cacheDirectory: tempDir, allowNetwork: false)
		let icon = service.cachedIcon(for: rule)
		XCTAssertNotNil(icon)
		XCTAssertEqual(icon?.size, NSSize(width: 32, height: 32))
	}

	func testConfigStoreFirstRunDetection() throws {
		let fm = FileManager.default
		let tempDir = fm.temporaryDirectory.appendingPathComponent("RiffRaffFirstRun-\(UUID().uuidString)", isDirectory: true)
		defer { try? fm.removeItem(at: tempDir) }

		let configURL = tempDir.appendingPathComponent("config.json")
		let first = ConfigStore(configFileURL: configURL)
		XCTAssertTrue(first.isFirstRun)
		XCTAssertEqual(first.config.hotKey, .defaultHotKey)
		XCTAssertTrue(fm.fileExists(atPath: configURL.path))

		let second = ConfigStore(configFileURL: configURL)
		XCTAssertFalse(second.isFirstRun)
		XCTAssertEqual(second.config.hotKey, .defaultHotKey)
	}

	func testTerminalAppPreferenceConfigAndLaunchHelpers() throws {
		var config = RiffRaffConfig.defaultConfig
		XCTAssertNil(config.terminalBundleID)
		XCTAssertEqual(CommandRunnerService.resolvedTerminalBundleID(configured: config.terminalBundleID), "com.apple.Terminal")
		XCTAssertEqual(CommandRunnerService.resolvedTerminalBundleID(configured: "   "), "com.apple.Terminal")
		XCTAssertEqual(CommandRunnerService.resolvedTerminalBundleID(configured: "com.googlecode.iterm2"), "com.googlecode.iterm2")

		config.terminalBundleID = "com.mitchellh.ghostty"
		let data = try JSONEncoder().encode(config)
		let decoded = try JSONDecoder().decode(RiffRaffConfig.self, from: data)
		XCTAssertEqual(decoded.terminalBundleID, "com.mitchellh.ghostty")

		let scriptURL = URL(fileURLWithPath: "/tmp/Riff-Raff.command")
		let directoryURL = URL(fileURLWithPath: "/Users/example/project")
		XCTAssertNil(CommandRunnerService.launchArguments(forTerminalBundleID: "com.apple.Terminal", scriptURL: scriptURL, directoryURL: directoryURL))
		XCTAssertNil(CommandRunnerService.launchArguments(forTerminalBundleID: "com.googlecode.iterm2", scriptURL: scriptURL, directoryURL: directoryURL))
		XCTAssertEqual(
			CommandRunnerService.launchArguments(forTerminalBundleID: "com.mitchellh.ghostty", scriptURL: scriptURL, directoryURL: directoryURL),
			["-e", "/tmp/Riff-Raff.command"]
		)
		XCTAssertEqual(
			CommandRunnerService.launchArguments(forTerminalBundleID: "org.alacritty", scriptURL: scriptURL, directoryURL: directoryURL),
			["--working-directory", "/Users/example/project", "-e", "/tmp/Riff-Raff.command"]
		)
	}

	func testHolidayTraditionsGranularLocaleAndInlineGrammar() throws {
		let gmt = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
		let oslo = try XCTUnwrap(TimeZone(identifier: "Europe/Oslo"))
		let london = try XCTUnwrap(TimeZone(identifier: "Europe/London"))
		let newYork = try XCTUnwrap(TimeZone(identifier: "America/New_York"))

		// Granular OS settings: British English language + Norwegian currency and/or Oslo timezone -> Scandinavian (NO).
		let britishWithNOK = Locale(identifier: "en_GB@currency=NOK")
		XCTAssertEqual(HolidayTradition.inferredRegionCode(locale: britishWithNOK, timeZone: oslo), "NO")
		XCTAssertEqual(HolidayTradition.automatic.resolved(for: britishWithNOK, timeZone: oslo), .scandinavian)
		XCTAssertEqual(HolidayTradition.automatic.resolved(for: Locale(identifier: "en_GB"), timeZone: oslo), .scandinavian)
		XCTAssertEqual(HolidayTradition.automatic.resolved(for: Locale(identifier: "en_GB"), timeZone: london), .english)
		XCTAssertEqual(HolidayTradition.automatic.resolved(for: Locale(identifier: "en_US@currency=CAD"), timeZone: gmt), .northAmerican)
		XCTAssertEqual(HolidayTradition.inferredRegionCode(locale: Locale(identifier: "en_US@currency=CAD"), timeZone: gmt), "CA")
		// Explicit non-default locale region (nb_NO) is preserved even when travelling to another timezone.
		XCTAssertEqual(HolidayTradition.automatic.resolved(for: Locale(identifier: "nb_NO"), timeZone: newYork), .scandinavian)
		XCTAssertEqual(HolidayTradition.automatic.resolved(for: Locale(identifier: "de_DE"), timeZone: gmt), .centralEuropean)
		XCTAssertEqual(HolidayTradition.automatic.resolved(for: Locale(identifier: "fr_FR"), timeZone: gmt), .westernEuropean)
		XCTAssertEqual(HolidayTradition.automatic.resolved(for: Locale(identifier: "ru_RU"), timeZone: gmt), .orthodox)

		// Date resolution across traditions (now = 2026-12-15 12:00 UTC).
		var utcCalendar = Calendar(identifier: .gregorian)
		utcCalendar.timeZone = gmt
		let now = try XCTUnwrap(utcCalendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 12)))
		let enGB = Locale(identifier: "en_GB")

		// Scandinavian & Central European celebrate Christmas on 24 Dec (9 days from 15 Dec).
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("days until xmas", now: now, calendar: utcCalendar, locale: enGB, tradition: .scandinavian)?.numericText, "9")
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("days until xmas", now: now, calendar: utcCalendar, locale: enGB, tradition: .centralEuropean)?.numericText, "9")
		// English, Western European & North American celebrate Christmas on 25 Dec (10 days from 15 Dec).
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("days until xmas", now: now, calendar: utcCalendar, locale: enGB, tradition: .english)?.numericText, "10")
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("days until xmas", now: now, calendar: utcCalendar, locale: enGB, tradition: .westernEuropean)?.numericText, "10")
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("days until xmas", now: now, calendar: utcCalendar, locale: enGB, tradition: .northAmerican)?.numericText, "10")
		// Eastern Orthodox celebrates Christmas on 7 Jan (23 days from 15 Dec 2026 -> 7 Jan 2027) and Christmas Eve on 6 Jan.
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("days until xmas", now: now, calendar: utcCalendar, locale: enGB, tradition: .orthodox)?.numericText, "23")
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("days until xmas eve", now: now, calendar: utcCalendar, locale: enGB, tradition: .orthodox)?.numericText, "22")
		// Automatic with Oslo timezone + British English + NOK resolves xmas to 24 Dec (9 days).
		var osloCalendar = Calendar(identifier: .gregorian)
		osloCalendar.timeZone = oslo
		let osloNow = try XCTUnwrap(osloCalendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 12)))
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("days until xmas", now: osloNow, calendar: osloCalendar, locale: britishWithNOK, tradition: .automatic)?.numericText, "9")

		// Explicit unambiguous names always stay fixed regardless of tradition.
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("days until christmas day", now: now, calendar: utcCalendar, locale: enGB, tradition: .scandinavian)?.numericText, "10")
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("days until julaften", now: now, calendar: utcCalendar, locale: enGB, tradition: .english)?.numericText, "9")

		// On-the-fly calendar grammar (leading, trailing, parenthetical, country+timezone).
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("days until scandinavian xmas", now: now, calendar: utcCalendar, locale: enGB, tradition: .english)?.numericText, "9")
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("days until english xmas", now: now, calendar: utcCalendar, locale: enGB, tradition: .scandinavian)?.numericText, "10")
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("days until xmas (orthodox)", now: now, calendar: utcCalendar, locale: enGB, tradition: .scandinavian)?.numericText, "23")
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("days until xmas in scandinavia", now: now, calendar: utcCalendar, locale: enGB, tradition: .english)?.numericText, "9")
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("days until xmas in norway", now: now, calendar: utcCalendar, locale: enGB, tradition: .english)?.numericText, "9")
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("days until xmas in england", now: now, calendar: utcCalendar, locale: enGB, tradition: .scandinavian)?.numericText, "10")
		// Sub-day queries combine both the regional holiday date AND the country's timezone (24 Dec 00:00 CET = 23 Dec 23:00 UTC -> 203h from 15 Dec 12:00 UTC).
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("hours until xmas in norway", now: now, calendar: utcCalendar, locale: enGB, tradition: .english)?.numericText, "203")
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("hours until xmas in england", now: now, calendar: utcCalendar, locale: enGB, tradition: .scandinavian)?.numericText, "228")
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("days until xmas per orthodox", now: now, calendar: utcCalendar, locale: enGB, tradition: .english)?.numericText, "23")
		// Greek Revised Julian: Christmas on 25 Dec, Easter on Orthodox Easter.
		XCTAssertEqual(DateCalculator.evaluateNaturalQuery("days until xmas in greece", now: now, calendar: utcCalendar, locale: enGB, tradition: .scandinavian)?.numericText, "10")

		// Orthodox Easter vs Western Easter (2027: Western Mar 28 = 103 days, Orthodox May 2 = 138 days).
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .days, argument: "until western easter 2027", now: now, calendar: utcCalendar, locale: enGB, tradition: .orthodox)?.numericText, "103")
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .days, argument: "until orthodox easter 2027", now: now, calendar: utcCalendar, locale: enGB, tradition: .scandinavian)?.numericText, "138")
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .days, argument: "until easter (orthodox) 2027", now: now, calendar: utcCalendar, locale: enGB, tradition: .english)?.numericText, "138")
		// 2026 Orthodox Easter was 12 April (247 days before 15 Dec 2026).
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .days, argument: "since orthodox easter 2026", now: now, calendar: utcCalendar, locale: enGB, tradition: .english)?.numericText, "247")

		// Regional moveable holidays: Canadian vs US Thanksgiving, Mother's Day, Father's Day.
		// 2026 Canadian Thanksgiving = 12 Oct (64 days before 15 Dec); US Thanksgiving = 26 Nov (19 days before 15 Dec).
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .days, argument: "since canadian thanksgiving", now: now, calendar: utcCalendar, locale: enGB)?.numericText, "64")
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .days, argument: "since thanksgiving in canada", now: now, calendar: utcCalendar, locale: enGB)?.numericText, "64")
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .days, argument: "since us thanksgiving", now: now, calendar: utcCalendar, locale: enGB)?.numericText, "19")
		// 2027 Norwegian Mother's Day = 2nd Sun Feb = 14 Feb 2027 (61 days after 15 Dec 2026).
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .days, argument: "until norwegian mother's day", now: now, calendar: utcCalendar, locale: enGB)?.numericText, "61")
		// 2027 British Mother's Day (Mothering Sunday) = 3 weeks before 28 Mar 2027 = 7 Mar 2027 (82 days after 15 Dec 2026).
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .days, argument: "until british mother's day", now: now, calendar: utcCalendar, locale: enGB)?.numericText, "82")
		// 2026 Nordic Father's Day = 2nd Sun Nov = 8 Nov 2026 (37 days before 15 Dec 2026).
		XCTAssertEqual(DateCalculator.evaluateCommand(unit: .days, argument: "since scandinavian father's day", now: now, calendar: utcCalendar, locale: enGB)?.numericText, "37")

		// Config encode/decode round-trip and legacy default fallback.
		var config = RiffRaffConfig.defaultConfig
		XCTAssertEqual(config.holidayTradition, .automatic)
		config.holidayTradition = .scandinavian
		let encoded = try JSONEncoder().encode(config)
		let decoded = try JSONDecoder().decode(RiffRaffConfig.self, from: encoded)
		XCTAssertEqual(decoded.holidayTradition, .scandinavian)

		let legacyJSON = Data("{\"maxResults\": 10}".utf8)
		let decodedLegacy = try JSONDecoder().decode(RiffRaffConfig.self, from: legacyJSON)
		XCTAssertEqual(decodedLegacy.holidayTradition, .automatic)
	}

	func testInternalCommandHintsAndDateExampleRows() throws {
		// Footer hint categories and active chip states.
		let rootFooter = InternalCommandHints.footer(for: "")
		XCTAssertEqual(rootFooter.category, "@ Commands")
		XCTAssertTrue(rootFooter.chips.contains(where: { $0.name == "days" && $0.insertionText == "@days " }))
		XCTAssertTrue(rootFooter.chips.contains(where: { $0.name == "help" && $0.insertionText == "@help" }))

		let daysFooter = InternalCommandHints.footer(for: "days until xmas")
		XCTAssertEqual(daysFooter.category, "Dates")
		XCTAssertTrue(daysFooter.chips.contains(where: { $0.name == "days" && $0.isActive }))
		XCTAssertTrue(daysFooter.syntaxTip?.contains("scandinavian") == true)

		let hoursFooter = InternalCommandHints.footer(for: "hours since 12:00 UTC")
		XCTAssertEqual(hoursFooter.category, "Dates")
		XCTAssertTrue(hoursFooter.chips.contains(where: { $0.name == "hours" && $0.isActive }))
		XCTAssertTrue(hoursFooter.syntaxTip?.contains("Timezones") == true)

		let netFooter = InternalCommandHints.footer(for: "dns example.com")
		XCTAssertEqual(netFooter.category, "Network")
		XCTAssertTrue(netFooter.chips.contains(where: { $0.name == "dns" && $0.isActive }))

		// Empty and incomplete date commands include selectable .searchInternal example rows below the header.
		let emptyDays = try XCTUnwrap(DateCalculationQuery.items(command: "days", argument: ""))
		XCTAssertGreaterThan(emptyDays.count, 1)
		XCTAssertTrue(emptyDays.dropFirst().allSatisfy { item in
			if case .utility(.searchInternal(let cmd)) = item.kind {
				return cmd.hasPrefix("days ")
			}
			return false
		})

		let incompleteDays = try XCTUnwrap(DateCalculationQuery.items(command: "days", argument: "until sc"))
		XCTAssertGreaterThan(incompleteDays.count, 1)
		XCTAssertTrue(incompleteDays.contains(where: { $0.title.contains("scandinavian xmas") }))

		// @prefs lists all tabs with General first when no filter is typed.
		let store = ConfigStore()
		let usage = UsageTracker()
		let router = QueryRouter(
			configStore: store,
			usageTracker: usage,
			spotlightService: SpotlightSearchService(applicationDirectories: [], includeSteamGames: false),
			pathBrowser: PathBrowserService(usageTracker: usage),
			alternativeApps: AlternativeAppsService()
		)
		router.query = "@prefs"
		XCTAssertEqual(router.results.count, SettingsTab.allCases.count)
		XCTAssertEqual(router.results.first?.id, "prefs:general")
	}
}
