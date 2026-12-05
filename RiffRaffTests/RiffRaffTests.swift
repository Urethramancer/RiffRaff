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
				["CFBundleURLSchemes": ["vscode"]]
			]
		]
		let aliases = SpotlightSearchService.extractBundleAliases(infoDictionary: info)
		XCTAssertTrue(aliases.contains("Code"))
		XCTAssertTrue(aliases.contains("VSCode"))
		XCTAssertTrue(aliases.contains("vscode"))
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
}
