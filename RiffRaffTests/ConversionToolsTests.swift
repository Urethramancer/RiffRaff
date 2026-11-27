import Foundation
import XCTest
@testable import RiffRaff

@MainActor
final class ConversionToolsTests: XCTestCase {
	func testHashesAndBase64UseTheOriginalFileBytes() throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: directory) }

		let source = directory.appendingPathComponent("source.txt")
		try Data("abc".utf8).write(to: source)
		func run(_ operation: ConversionRequest.Operation, file: URL) throws -> ConversionTools.Output {
			try ConversionTools.run(ConversionRequest(operation: operation, source: .file(file)))
		}
		XCTAssertEqual(try run(.sha256, file: source), .text("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"))
		XCTAssertEqual(try run(.sha512, file: source), .text(
			"ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f"))
		XCTAssertEqual(try run(.base64Encode, file: source), .text("YWJj"))
		XCTAssertThrowsError(try run(.sha256, file: directory))

		let encoded = directory.appendingPathComponent("encoded.txt")
		try Data(" YW\r\nJj\t".utf8).write(to: encoded)
		XCTAssertEqual(try run(.base64Decode, file: encoded), .text("abc"))
		try Data("AP+A".utf8).write(to: encoded)
		XCTAssertEqual(try run(.base64Decode, file: encoded), .bytes(Data([0, 255, 128])))
		try Data("YW-Jj".utf8).write(to: encoded)
		XCTAssertThrowsError(try run(.base64Decode, file: encoded))
	}

	func testURLComponentConversionAndClipboardInput() throws {
		let source = ConversionRequest(operation: .urlEncode, source: .clipboard)
		XCTAssertEqual(try ConversionTools.run(source, clipboardText: "ø + /?&"), .text("%C3%B8%20%2B%20%2F%3F%26"))
		XCTAssertThrowsError(try ConversionTools.run(source))
		XCTAssertEqual(try run(.urlDecode, "%C3%B8+%2F"), .text("ø+/"))
		XCTAssertThrowsError(try run(.urlDecode, "%zz"))
	}

	func testJSONKeepsNumberAndStringTokensIntact() throws {
		let input = #" { "z" : 90071992547409931234, "a" : [ {}, "a, : [ ] \" b", [] ] } "#
		let compact = #"{"z":90071992547409931234,"a":[{},"a, : [ ] \" b",[]]}"#
		let pretty = #"""
		{
		  "z": 90071992547409931234,
		  "a": [
		    {},
		    "a, : [ ] \" b",
		    []
		  ]
		}
		"""#
		XCTAssertEqual(try run(.jsonCompact, input), .text(compact))
		XCTAssertEqual(try run(.jsonFormat, input), .text(pretty))
		XCTAssertEqual(try run(.jsonCompact, "\u{FEFF} [ ] "), .text("[]"))
		XCTAssertEqual(try run(.jsonFormat, " true "), .text("true"))
		XCTAssertThrowsError(try run(.jsonFormat, "{"))
		XCTAssertThrowsError(try run(.jsonCompact, "{\"x\": [1,]}"))
	}

	func testTimestampsAndUUIDs() throws {
		XCTAssertEqual(try run(.timestamp, "0"), .text("1970-01-01T00:00:00Z"))
		XCTAssertEqual(try run(.timestamp, "-1"), .text("1969-12-31T23:59:59Z"))
		XCTAssertEqual(try run(.timestamp, "1970-01-01T01:00:00+01:00"), .text("0"))
		XCTAssertEqual(try run(.timestamp, "1970-01-01T00:00:00.125Z"), .text("0.125"))
		XCTAssertEqual(try run(.timestamp, "1970-01-02"), .text("86400"))
		XCTAssertThrowsError(try run(.timestamp, "2026-02-30"))
		XCTAssertThrowsError(try run(.timestamp, "NaN"))
		let request = ConversionRequest(operation: .uuid, source: .none)
		guard case .text(let uuid) = try ConversionTools.run(request) else { return XCTFail("Expected a UUID string") }
		XCTAssertNotNil(UUID(uuidString: uuid))
		XCTAssertNotEqual(try ConversionTools.run(request), .text(uuid))
	}

	func testQueriesResolveFilePathsAndUseTheCapturedSelection() throws {
		let directory = URL(fileURLWithPath: "/project", isDirectory: true)
		let selected = directory.appendingPathComponent("selected.txt")
		func items(_ command: String, _ argument: String) throws -> [LauncherItem] {
			try XCTUnwrap(ConversionToolQuery.items(command: command, argument: argument, directory: directory, selectedFile: selected))
		}
		XCTAssertEqual(try items("hash", #"sha512 "a b.txt""#).first?.kind,
			.utility(.conversion(ConversionRequest(operation: .sha512, source: .file(directory.appendingPathComponent("a b.txt"))))))
		XCTAssertEqual(try items("json", "").map(\.kind), [
			.utility(.conversion(ConversionRequest(operation: .jsonFormat, source: .clipboard))),
			.utility(.conversion(ConversionRequest(operation: .jsonCompact, source: .clipboard)))
		])
		XCTAssertEqual(try items("file", "decode").map(\.kind),
			[.utility(.conversion(ConversionRequest(operation: .base64Decode, source: .file(selected))))])
		XCTAssertEqual(try items("uuid", "extra").first?.kind, .utility(.informational))
	}

	private func run(_ operation: ConversionRequest.Operation, _ text: String) throws -> ConversionTools.Output {
		try ConversionTools.run(ConversionRequest(operation: operation, source: .text(text)))
	}
}
