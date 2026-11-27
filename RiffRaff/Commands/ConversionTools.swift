import CryptoKit
import Foundation

/// The operation and source the user selects before running a conversion.
nonisolated struct ConversionRequest: Equatable, Sendable {
	enum Operation: String, Sendable {
		case uuid, sha256, sha512, base64Encode, base64Decode, urlEncode, urlDecode, jsonFormat, jsonCompact, timestamp

		var title: String {
			switch self {
			case .uuid: "Generate UUID"
			case .sha256: "SHA-256 Hash"
			case .sha512: "SHA-512 Hash"
			case .base64Encode: "Encode Base64"
			case .base64Decode: "Decode Base64"
			case .urlEncode: "Encode URL Component"
			case .urlDecode: "Decode URL Component"
			case .jsonFormat: "Format JSON"
			case .jsonCompact: "Compact JSON"
			case .timestamp: "Convert Timestamp"
			}
		}
	}

	enum Source: Equatable, Sendable {
		case none, text(String), clipboard, file(URL)
	}

	let operation: Operation
	let source: Source
}

/// Converts text and file contents without UI or clipboard side effects.
nonisolated enum ConversionTools {
	enum Output: Equatable, Sendable {
		case text(String), bytes(Data)
	}

	enum ConversionError: LocalizedError {
		case invalidFile, unreadableFile, invalidBase64, invalidURLComponent, invalidJSON, invalidTimestamp, missingText

		var errorDescription: String? {
			switch self {
			case .invalidFile: "Choose an existing regular file."
			case .unreadableFile: "Riff-Raff couldn’t read the file."
			case .invalidBase64: "The file does not contain valid Base64."
			case .invalidURLComponent: "The input contains an invalid percent escape or invalid UTF-8."
			case .invalidJSON: "Enter valid JSON or copy it to the clipboard."
			case .invalidTimestamp: "Enter UNIX seconds, a UTC date (YYYY-MM-DD), or an ISO 8601 date and time with a zone."
			case .missingText: "There’s no text on the clipboard."
			}
		}
	}

	static func run(_ request: ConversionRequest, clipboardText: String? = nil) throws -> Output {
		switch request.operation {
		case .uuid:
			return .text(UUID().uuidString.lowercased())
		case .sha256, .sha512, .base64Encode, .base64Decode:
			guard case .file(let inputURL) = request.source else { throw ConversionError.invalidFile }
			let url = inputURL.resolvingSymlinksInPath()
			guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
				throw ConversionError.invalidFile
			}
			do {
				switch request.operation {
				case .sha256: return .text(try hash(url, using: SHA256()))
				case .sha512: return .text(try hash(url, using: SHA512()))
				case .base64Encode: return .text(try Data(contentsOf: url, options: .mappedIfSafe).base64EncodedString())
				case .base64Decode:
					let input = try Data(contentsOf: url, options: .mappedIfSafe)
					let compact = Data(input.filter { $0 != 32 && $0 != 9 && $0 != 10 && $0 != 13 })
					guard let decoded = Data(base64Encoded: compact) else { throw ConversionError.invalidBase64 }
					if let text = String(data: decoded, encoding: .utf8) { return .text(text) }
					return .bytes(decoded)
				default: preconditionFailure("Expected a file operation")
				}
			} catch let error as ConversionError {
				throw error
			} catch {
				throw ConversionError.unreadableFile
			}
		case .urlEncode, .urlDecode, .jsonFormat, .jsonCompact, .timestamp:
			let text: String
			switch request.source {
			case .text(let input): text = input
			case .clipboard:
				guard let clipboardText else { throw ConversionError.missingText }
				text = clipboardText
			default: throw ConversionError.missingText
			}
			switch request.operation {
			case .urlEncode:
				let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
				guard let encoded = text.addingPercentEncoding(withAllowedCharacters: unreserved) else {
					throw ConversionError.invalidURLComponent
				}
				return .text(encoded)
			case .urlDecode:
				guard let decoded = text.removingPercentEncoding else { throw ConversionError.invalidURLComponent }
				return .text(decoded)
			case .jsonFormat, .jsonCompact:
				return .text(try formatJSON(text, pretty: request.operation == .jsonFormat))
			case .timestamp:
				return .text(try convertTimestamp(text))
			default: preconditionFailure("Expected a text operation")
			}
		}
	}

	private static func hash<H: HashFunction>(_ url: URL, using algorithm: H) throws -> String {
		let file = try FileHandle(forReadingFrom: url)
		defer { try? file.close() }
		var digest = algorithm
		while let data = try file.read(upToCount: 256 * 1024), !data.isEmpty {
			try Task.checkCancellation()
			digest.update(data: data)
		}
		return digest.finalize().map { String(format: "%02x", $0) }.joined()
	}

	private static func formatJSON(_ text: String, pretty: Bool) throws -> String {
		let input = text.first == "\u{FEFF}" ? text.dropFirst() : text[...]
		let data = Data(input.utf8)
		guard !data.contains(0) else { throw ConversionError.invalidJSON }
		do {
			_ = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
		} catch {
			throw ConversionError.invalidJSON
		}

		// Rewrite whitespace in the original tokens to preserve number precision, key order and escapes.
		var compact: [UInt8] = []
		compact.reserveCapacity(data.count)
		var inString = false
		var escaping = false
		for byte in data {
			// Foundation accepts trailing commas. Keep the result valid JSON.
			if !inString, (byte == 125 || byte == 93), compact.last == 44 {
				throw ConversionError.invalidJSON
			}
			if inString || (byte != 32 && byte != 9 && byte != 10 && byte != 13) { compact.append(byte) }
			updateStringState(byte, inString: &inString, escaping: &escaping)
		}
		guard pretty else { return String(decoding: compact, as: UTF8.self) }

		var result: [UInt8] = []
		var depth = 0
		func newline() {
			result.append(10)
			result.append(contentsOf: repeatElement(32, count: depth * 2))
		}
		for (index, byte) in compact.enumerated() {
			if inString {
				result.append(byte)
			} else {
				switch byte {
				case 123, 91: // { or [
					result.append(byte)
					depth += 1
					let close: UInt8 = byte == 123 ? 125 : 93
					if compact[index + 1] != close { newline() }
				case 125, 93: // } or ]
					depth -= 1
					let open: UInt8 = byte == 125 ? 123 : 91
					if compact[index - 1] != open { newline() }
					result.append(byte)
				case 44: // ,
					result.append(byte)
					newline()
				case 58: // :
					result.append(contentsOf: [58, 32])
				default:
					result.append(byte)
				}
			}
			updateStringState(byte, inString: &inString, escaping: &escaping)
		}
		return String(decoding: result, as: UTF8.self)
	}

	private static func updateStringState(_ byte: UInt8, inString: inout Bool, escaping: inout Bool) {
		if escaping {
			escaping = false
		} else if inString && byte == 92 {
			escaping = true
		} else if byte == 34 {
			inString.toggle()
		}
	}

	private static func convertTimestamp(_ input: String) throws -> String {
		let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
		let iso = ISO8601DateFormatter()
		iso.timeZone = TimeZone(secondsFromGMT: 0)
		if let seconds = Double(text), seconds.isFinite,
		   text.range(of: #"^[+-]?[0-9]+(?:\.[0-9]+)?$"#, options: .regularExpression) != nil {
			guard (-62_135_596_800..<253_402_300_800).contains(seconds) else { throw ConversionError.invalidTimestamp }
			if seconds.rounded(.towardZero) != seconds { iso.formatOptions.insert(.withFractionalSeconds) }
			return iso.string(from: Date(timeIntervalSince1970: seconds))
		}

		let date: Date?
		if text.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil {
			let calendarDate = DateFormatter()
			calendarDate.locale = Locale(identifier: "en_US_POSIX")
			calendarDate.calendar = Calendar(identifier: .gregorian)
			calendarDate.timeZone = TimeZone(secondsFromGMT: 0)
			calendarDate.dateFormat = "yyyy-MM-dd"
			date = calendarDate.date(from: text).flatMap { calendarDate.string(from: $0) == text ? $0 : nil }
		} else {
			iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
			let fractional = iso.date(from: text)
			iso.formatOptions = .withInternetDateTime
			date = fractional ?? iso.date(from: text)
		}
		guard let date else { throw ConversionError.invalidTimestamp }
		let seconds = (date.timeIntervalSince1970 * 1000).rounded() / 1000
		return String(seconds).replacingOccurrences(of: #"\.0$"#, with: "", options: .regularExpression)
	}
}
