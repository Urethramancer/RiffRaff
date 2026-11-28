import AppKit
import XCTest
@testable import RiffRaff

@MainActor
final class TextToolTests: XCTestCase {
	func testSecurePasswordsUseRequestedLengthsAndConcealedTransientClipboardItems() async throws {
		XCTAssertEqual(PasswordSpec(""), .characters(20))
		XCTAssertEqual(PasswordSpec("12"), .characters(12))
		XCTAssertEqual(PasswordSpec("c5"), .words(5))
		XCTAssertNil(PasswordSpec("0"))
		XCTAssertNil(PasswordSpec("c33"))
		let defaultValue = try await PasswordGenerator.generate(.characters(20))
		let shortValue = try await PasswordGenerator.generate(.characters(12))
		let words = try await PasswordGenerator.generate(.words(5))
		XCTAssertEqual(defaultValue.count, 20)
		XCTAssertEqual(shortValue.count, 12)
		XCTAssertEqual(words.split(separator: "-").count, 5)
		XCTAssertTrue(words.allSatisfy { $0.isLowercase || $0 == "-" })
		XCTAssertEqual(Set(PasswordGenerator.dictionaryWords("WORD\nword\na\nnot-a-word\nSafe")), ["word", "safe"])
		let item = TextToolController.passwordItem("fixture")
		XCTAssertTrue(item.types.contains(.init("org.nspasteboard.ConcealedType")))
		XCTAssertTrue(item.types.contains(.init("org.nspasteboard.TransientType")))
		XCTAssertEqual(item.string(forType: .string), "fixture")
	}

	func testColourFormatsResolveEquivalentValuesAndExposeSeparateCopyRows() throws {
		let red = try XCTUnwrap(ColourValue.parse("#f00"))
		XCTAssertEqual(red.hex, "#FF0000")
		XCTAssertEqual(red.rgb, "rgb(255, 0, 0)")
		XCTAssertEqual(red.hsl, "hsl(0, 100%, 50%)")
		XCTAssertEqual(ColourValue.parse("rgb(100% 0% 0%)"), red)
		XCTAssertEqual(ColourValue.parse("hsl(-360, 100%, 50%)"), red)
		XCTAssertEqual(ColourValue.parse("rgba(255, 0, 0, 0.5)")?.hex, "#FF000080")
		XCTAssertNil(ColourValue.parse("hsl(0, 150%, 50%)"))
		XCTAssertNil(ColourValue.parse("rgb(256, 0, 0)"))
		let results = TextToolQuery.items(command: "colour", argument: "#f00", rawQuery: "@colour #f00",
			directory: URL(fileURLWithPath: "/fixture"))
		XCTAssertEqual(results?.map(\.kind), [red.hex, red.rgb, red.hsl].map { .utility(.copyToolText($0, colour: red)) })
	}

	func testUnitConversionsCoverEverySupportedDimension() {
		let fixtures: [(String, String)] = [
			("0 C to F", "32 °F"), ("32 Fahrenheit to Celsius", "0 °C"), ("-40 °C to °F", "-40 °F"),
			("1 mile to kilometres", "1.609344 km"), ("2.54 cm to inches", "1 in"),
			("1000 g to kg", "1 kg"), ("1000 ml to litres", "1 L"),
			("1 m/s to km/h", "3.6 km/h"), ("1 mph to km/h", "1.609344 km/h"),
		]
		for (input, expected) in fixtures { XCTAssertEqual(UnitConversions.convert(input), expected, input) }
		XCTAssertNil(UnitConversions.convert("1 km to kg"))
		XCTAssertNil(UnitConversions.convert("nan km to miles"))
	}

	func testRegexEnginesReportCaptureGroupsAndInvalidPatterns() async throws {
		let icu = try await ClipboardRegex.test(#"(item\d+)-(\w+)"#, engine: .icu, clipboard: "item1-blue item2-red")
		let ere = try await ClipboardRegex.test("([[:alpha:]]+)-([[:digit:]]+)", engine: .ere, clipboard: "abc-123")
		XCTAssertTrue(icu.contains("2 matches"))
		XCTAssertTrue(icu.contains("Group 2  \"blue\""))
		XCTAssertTrue(ere.contains("1 match"))
		XCTAssertTrue(ere.contains("Group 1  \"abc\""))
		XCTAssertTrue(ere.contains("Group 2  \"123\""))
		let empty = try await ClipboardRegex.test("a*", engine: .ere, clipboard: "🌍")
		XCTAssertTrue(empty.contains("2 matches"))
		for engine in [RegexEngine.icu, .ere] {
			do {
				_ = try await ClipboardRegex.test("(", engine: engine, clipboard: "fixture")
				XCTFail("Invalid pattern must fail for \(engine)")
			} catch {
				XCTAssertTrue(error.localizedDescription.contains(engine.title))
			}
		}
		let capped = try await ClipboardRegex.test("a", engine: .icu, clipboard: String(repeating: "a", count: 66_000))
		XCTAssertTrue(capped.contains("First 100 matches"))
		XCTAssertTrue(capped.contains("first 64 KiB"))
		XCTAssertFalse(capped.contains("Match 101"))
		let raw = TextToolQuery.regexInput("@regex ere literal  ")
		XCTAssertEqual(raw.0, .ere)
		XCTAssertEqual(raw.1, "literal  ")
	}

	func testUnifiedDiffShowsChangesAndMissingNewline() throws {
		let output = try TextFileDiff.unified(original: "alpha\nold\nlast", clipboard: "alpha\nnew\nlast\n", label: "sample.txt")
		XCTAssertEqual(output, """
		--- sample.txt
		+++ Clipboard
		@@ -1,3 +1,3 @@
		 alpha
		-old
		-last
		\\ No newline at end of file
		+new
		+last

		""")
		XCTAssertTrue(try TextFileDiff.unified(original: "", clipboard: "new\n", label: "sample.txt").contains("@@ -0,0 +1,1 @@"))
		XCTAssertTrue(try TextFileDiff.unified(original: "é\n", clipboard: "e\u{301}\n", label: "sample.txt").contains("@@"))
		XCTAssertTrue(try TextFileDiff.unified(original: "a\r\n", clipboard: "a\n", label: "sample.txt").contains("-a\r\n"))
	}

	func testFileToolsExposeTheCapturedFileForDiffWithoutReadingIt() {
		let file = URL(fileURLWithPath: "/fixture/No File Here.txt")
		let result = ConversionToolQuery.items(command: "file", argument: "diff", directory: file.deletingLastPathComponent(), selectedFile: file)
		XCTAssertEqual(result?.map(\.kind), [.utility(.textTool(.diff(file)))])
		let typed = TextToolQuery.items(command: "diff", argument: "'No File Here.txt'", rawQuery: "@diff 'No File Here.txt'",
			directory: file.deletingLastPathComponent())
		XCTAssertEqual(typed?.map(\.kind), result?.map(\.kind))
	}

	func testDiffRejectsInvalidUTF8AndOversizedFiles() async throws {
		let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		defer { try? FileManager.default.removeItem(at: file) }
		for (data, message) in [(Data([0xff]), "UTF-8"), (Data(repeating: 0x61, count: TextFileDiff.byteLimit + 1), "exceeds")] {
			try data.write(to: file)
			do {
				_ = try await TextFileDiff.compare(file, clipboard: "fixture")
				XCTFail("Invalid diff input should fail")
			} catch {
				XCTAssertTrue(error.localizedDescription.contains(message))
			}
		}
	}
}
