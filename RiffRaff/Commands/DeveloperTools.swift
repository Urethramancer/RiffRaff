import Darwin
import Foundation

nonisolated enum DeveloperToolError: LocalizedError {
	case message(String)

	var errorDescription: String? {
		switch self { case .message(let message): message }
	}
}

nonisolated struct SSHDestination: Equatable, Sendable {
	let host: String
	let user: String?
	let port: UInt16?

	init?(_ input: String) {
		guard !input.isEmpty, input.utf8.count <= 320, !input.contains(where: \.isWhitespace) else { return nil }
		let endpoint = input.hasPrefix("ssh://") ? String(input.dropFirst(6)) : input
		let parts = endpoint.split(separator: "@", omittingEmptySubsequences: false)
		guard (1...2).contains(parts.count), let target = parts.last else { return nil }
		if parts.count == 2 {
			guard Self.isIdentifier(parts[0], maximum: 64) else { return nil }
			user = String(parts[0])
		} else {
			user = nil
		}
		if target.hasPrefix("[") {
			guard let closing = target.firstIndex(of: "]") else { return nil }
			let address = target[target.index(after: target.startIndex)..<closing]
			guard Self.isIPv6(address) else { return nil }
			host = String(address)
			let suffix = target[target.index(after: closing)...]
			if suffix.isEmpty { port = nil }
			else {
				guard suffix.first == ":", let number = Self.portNumber(suffix.dropFirst()) else { return nil }
				port = number
			}
		} else if Self.isIPv6(target) {
			host = String(target)
			port = nil
		} else {
			let pieces = target.split(separator: ":", omittingEmptySubsequences: false)
			guard (1...2).contains(pieces.count), Self.isIdentifier(pieces[0], maximum: 253) else { return nil }
			host = String(pieces[0])
			if pieces.count == 2 {
				guard let value = Self.portNumber(pieces[1]) else { return nil }
				port = value
			} else {
				port = nil
			}
		}
	}

	var hostAndPort: String {
		let address = host.contains(":") ? "[\(host)]" : host
		return port.map { "\(address):\($0)" } ?? address
	}

	var label: String { (user.map { "\($0)@" } ?? "") + hostAndPort }
	var historyKey: String { "ssh:\(hostAndPort)" }

	var arguments: [String] {
		var arguments: [String] = []
		if let port { arguments += ["-p", String(port)] }
		if let user { arguments += ["-l", user] }
		return arguments + ["--", host]
	}

	var terminalCommand: String {
		"/usr/bin/ssh " + arguments.map(CommandRunnerService.shellQuote).joined(separator: " ")
	}

	private static func isIdentifier(_ value: Substring, maximum: Int) -> Bool {
		guard !value.isEmpty, value.utf8.count <= maximum, value.first != "-" else { return false }
		return value.utf8.allSatisfy {
			(48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0)
		}
	}

	private static func isIPv6(_ value: Substring) -> Bool {
		let pieces = value.split(separator: "%", maxSplits: 1, omittingEmptySubsequences: false)
		guard let address = pieces.first, pieces.count == 1 || isIdentifier(pieces[1], maximum: 64) else { return false }
		var ipv6 = in6_addr()
		return inet_pton(AF_INET6, String(address), &ipv6) == 1
	}

	private static func portNumber(_ value: Substring) -> UInt16? {
		guard !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) }),
			let port = UInt16(value), port > 0 else { return nil }
		return port
	}
}

nonisolated struct ManualPage: Equatable, Sendable {
	let section: String?
	let page: String

	init?(_ input: String) {
		let parts = input.split(whereSeparator: \.isWhitespace)
		guard (1...2).contains(parts.count), let title = parts.last, title.utf8.count <= 128, title.first != "-",
			title.utf8.allSatisfy({ Self.isLetterOrNumber($0) || [43, 45, 46, 58, 64, 95].contains($0) }) else { return nil }
		if parts.count == 2 {
			let value = parts[0]
			guard value.utf8.count <= 8, let first = value.utf8.first, (48...57).contains(first),
				value.utf8.allSatisfy(Self.isLetterOrNumber) else { return nil }
			section = String(value)
		} else {
			section = nil
		}
		page = String(title)
	}

	var label: String { section.map { "\(page)(\($0))" } ?? page }

	@concurrent func load() async throws -> String {
		let arguments = (section.map { [$0] } ?? []) + [page]
		let output = try await BoundedCommand.run("/usr/bin/man", arguments: ["-P", "/bin/cat"] + arguments,
			timeout: .seconds(5), byteLimit: 256 * 1024,
			environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "MANPAGER": "/bin/cat", "MANWIDTH": "100", "LC_ALL": "en_US.UTF-8"])
		if output.timedOut { throw DeveloperToolError.message("Loading the local manual page timed out.") }
		guard output.status == 0, !output.text.isEmpty else {
			throw DeveloperToolError.message("No local manual page was found for \(label).")
		}
		let text = Self.removeOverstrike(output.text)
		return output.truncated ? text + "\n\nManual page output limit reached." : text
	}

	static func removeOverstrike(_ text: String) -> String {
		var characters: [Character] = []
		for character in text {
			if character == "\u{8}" {
				if let last = characters.last, !last.isNewline { characters.removeLast() }
			} else {
				characters.append(character)
			}
		}
		return String(characters)
	}

	private static func isLetterOrNumber(_ value: UInt8) -> Bool {
		(48...57).contains(value) || (65...90).contains(value) || (97...122).contains(value)
	}
}
