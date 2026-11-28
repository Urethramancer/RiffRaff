import Foundation
import Security

nonisolated enum PasswordSpec: Equatable, Sendable {
	case characters(Int)
	case words(Int)

	init?(_ argument: String) {
		if argument.isEmpty { self = .characters(20); return }
		let words = argument.first?.lowercased() == "c"
		let digits = words ? argument.dropFirst() : argument[...]
		guard digits.utf8.allSatisfy({ (48...57).contains($0) }), let count = Int(digits),
			(1...(words ? 32 : 1024)).contains(count) else { return nil }
		self = words ? .words(count) : .characters(count)
	}
}

nonisolated enum PasswordGenerator {
	private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789!@#$%^&*_-+=")

	@concurrent static func generate(_ spec: PasswordSpec) async throws -> String {
		switch spec {
		case .characters(let count):
			guard (1...1024).contains(count) else { throw TextToolError.message("Choose a length from 1 to 1,024 characters.") }
			return String(try (0..<count).map { _ in alphabet[try randomIndex(in: alphabet.count)] })
		case .words(let count):
			guard (1...32).contains(count) else { throw TextToolError.message("Choose between 1 and 32 words.") }
			let data = try BoundedTextFile.read(URL(fileURLWithPath: "/usr/share/dict/words"), limit: 8 * 1024 * 1024)
			let words = dictionaryWords(data)
			guard words.count >= 1000 else { throw TextToolError.message("The macOS dictionary is unavailable or incomplete.") }
			return try (0..<count).map { _ in words[try randomIndex(in: words.count)] }.joined(separator: "-")
		}
	}

	static func dictionaryWords(_ text: String) -> [String] {
		var words = Set<String>()
		for word in text.split(whereSeparator: \.isNewline) {
			if Task.isCancelled { break }
			guard (4...10).contains(word.utf8.count), word.utf8.allSatisfy({
				(65...90).contains($0) || (97...122).contains($0)
			}) else { continue }
			words.insert(word.lowercased())
		}
		return Array(words)
	}

	private static func randomIndex(in count: Int) throws -> Int {
		try Task.checkCancellation()
		let modulus = UInt64(count)
		let space = UInt64(UInt32.max) + 1
		let limit = space - space % modulus
		while true {
			var random: UInt32 = 0
			let status = withUnsafeMutableBytes(of: &random) {
				SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!)
			}
			guard status == errSecSuccess else { throw TextToolError.message("macOS could not generate secure random bytes.") }
			let value = UInt64(random)
			if value < limit { return Int(value % modulus) }
		}
	}
}
