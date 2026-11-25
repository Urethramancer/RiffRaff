import Foundation
import UniformTypeIdentifiers
import XCTest
@testable import RiffRaff

@MainActor
final class RiffRaffTests: XCTestCase {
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
		XCTAssertEqual(MathEvaluator.evaluate("24 * 17"), "408")
		XCTAssertEqual(MathEvaluator.evaluate("= (10 + 5) / 3"), "5")
		XCTAssertEqual(MathEvaluator.evaluate("2^10"), "1024")
		XCTAssertEqual(MathEvaluator.evaluate("sqrt(81) + 1"), "10")
		XCTAssertNil(MathEvaluator.evaluate("42"))
		XCTAssertNil(MathEvaluator.evaluate("10 / 0"))
		XCTAssertNil(MathEvaluator.evaluate("2 + ("))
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
}
