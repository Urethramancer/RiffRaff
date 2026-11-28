import Darwin
import dnssd
import Foundation

nonisolated enum DNSRecordType: String, CaseIterable, Sendable {
	case A, AAAA, MX, TXT, CNAME, NS, SOA, SRV, CAA, PTR

	var code: UInt16 {
		switch self {
		case .A: 1
		case .AAAA: 28
		case .MX: 15
		case .TXT: 16
		case .CNAME: 5
		case .NS: 2
		case .SOA: 6
		case .SRV: 33
		case .CAA: 257
		case .PTR: 12
		}
	}
}

nonisolated enum DNSDiagnostics {
	private final class Answers {
		var values: [String] = []
		var error: Int32?
		var finishedBatch = false
	}

	@concurrent static func resolve(_ host: String) async throws -> String {
		if let reverse = reverseName(host) { return try await records(reverse, type: .PTR) }
		return try await addresses(host).joined(separator: "\n")
	}

	@concurrent static func firstAddress(_ host: String) async throws -> String {
		if NetworkDiagnostics.ipFamily(host) != nil { return host }
		let results = try await addresses(host)
		guard let address = results.first(where: { NetworkDiagnostics.ipFamily($0) == AF_INET }) ?? results.first else {
			throw NetworkDiagnostics.Failure.message("No IP addresses found.")
		}
		return address
	}

	@concurrent static func records(_ name: String, type: DNSRecordType) async throws -> String {
		let name = type == .PTR ? (reverseName(name) ?? name) : name
		let answers = Answers()
		var service: DNSServiceRef?
		let status = DNSServiceQueryRecord(&service, UInt32(kDNSServiceFlagsTimeout), 0, name, type.code, 1, {
			_, flags, _, error, name, code, _, count, bytes, ttl, context in
			guard let context else { return }
			let answer = Unmanaged<Answers>.fromOpaque(context).takeUnretainedValue()
			answer.finishedBatch = flags & UInt32(kDNSServiceFlagsMoreComing) == 0
			guard error == 0 else { answer.error = error; return }
			guard flags & UInt32(kDNSServiceFlagsAdd) != 0, answer.values.count < 128,
				let name, let bytes, let kind = DNSRecordType.allCases.first(where: { $0.code == code }) else { return }
			let data = Array(UnsafeRawBufferPointer(start: bytes, count: Int(count)))
			let value = DNSDiagnostics.recordValue(type: kind, data: data) ?? "Unavailable"
			answer.values.append("\(String(cString: name))  \(kind.rawValue)  \(ttl)s  \(value.prefix(1024))")
		}, Unmanaged.passUnretained(answers).toOpaque())
		return try await waitForAnswers(service, status: status, answers: answers).joined(separator: "\n")
	}

	@concurrent private static func addresses(_ host: String) async throws -> [String] {
		try await withThrowingTaskGroup(of: Result<[String], Error>.self) { group in
			for family in [UInt32(kDNSServiceProtocol_IPv4), UInt32(kDNSServiceProtocol_IPv6)] {
				group.addTask {
					do { return .success(try await addresses(host, family: family)) }
					catch { return .failure(error) }
				}
			}
			var values = Set<String>()
			var error: Error?
			for try await result in group {
				switch result {
				case .success(let addresses): values.formUnion(addresses)
				case .failure(let failure): error = error ?? failure
				}
			}
			try Task.checkCancellation()
			if !values.isEmpty { return values.sorted() }
			throw error ?? NetworkDiagnostics.Failure.message("No IP addresses found.")
		}
	}

	@concurrent private static func addresses(_ host: String, family: UInt32) async throws -> [String] {
		let answer = Answers()
		var service: DNSServiceRef?
		let status = DNSServiceGetAddrInfo(&service, UInt32(kDNSServiceFlagsTimeout), 0, family, host, {
			_, flags, _, error, _, address, _, context in
			guard let context else { return }
			let answer = Unmanaged<Answers>.fromOpaque(context).takeUnretainedValue()
			answer.finishedBatch = flags & UInt32(kDNSServiceFlagsMoreComing) == 0
			guard error == 0 else { answer.error = error; return }
			guard flags & UInt32(kDNSServiceFlagsAdd) != 0, answer.values.count < 128,
				let address, let value = NetworkDiagnostics.numericAddress(address) else { return }
			answer.values.append(value)
		}, Unmanaged.passUnretained(answer).toOpaque())
		return try await waitForAnswers(service, status: status, answers: answer)
	}

	private static func waitForAnswers(_ service: DNSServiceRef?, status: Int32, answers: Answers) async throws -> [String] {
		guard status == 0, let service else { throw failure(status) }
		defer { DNSServiceRefDeallocate(service) }

		let fd = DNSServiceRefSockFD(service)
		guard fd >= 0 else { throw NetworkDiagnostics.Failure.message("The macOS DNS service is unavailable.") }
		let deadline = ContinuousClock.now + .seconds(6)
		var settle: ContinuousClock.Instant?
		while ContinuousClock.now < deadline {
			try Task.checkCancellation()
			var event = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
			if poll(&event, 1, 0) > 0 {
				let result = DNSServiceProcessResult(service)
				guard result == 0 else { throw failure(result) }
				settle = answers.finishedBatch ? ContinuousClock.now + .milliseconds(300) : nil
			}
			if let settle, ContinuousClock.now >= settle { break }
			try await Task.sleep(for: .milliseconds(25))
		}
		if !answers.values.isEmpty { return Array(Set(answers.values)).sorted() }
		if let error = answers.error { throw failure(error) }
		throw NetworkDiagnostics.Failure.message("DNS lookup timed out.")
	}

	private static func failure(_ code: Int32) -> NetworkDiagnostics.Failure {
		switch Int(code) {
		case kDNSServiceErr_NoSuchRecord, kDNSServiceErr_NoSuchName: .message("No matching DNS records.")
		case kDNSServiceErr_Timeout: .message("DNS lookup timed out.")
		default: .message("The macOS DNS service returned error \(code).")
		}
	}

	static func reverseName(_ ip: String) -> String? {
		var ipv4 = in_addr()
		if inet_pton(AF_INET, ip, &ipv4) == 1 {
			return ip.split(separator: ".").reversed().joined(separator: ".") + ".in-addr.arpa."
		}
		let host = String(ip.prefix { $0 != "%" })
		var ipv6 = in6_addr()
		guard inet_pton(AF_INET6, host, &ipv6) == 1 else { return nil }
		let hex = withUnsafeBytes(of: &ipv6) { $0.map { String(format: "%02x", $0) }.joined() }
		return hex.reversed().map(String.init).joined(separator: ".") + ".ip6.arpa."
	}

	static func recordValue(type: DNSRecordType, data: [UInt8]) -> String? {
		var cursor = 0
		func number(_ count: Int) -> UInt32? {
			guard cursor + count <= data.count else { return nil }
			defer { cursor += count }
			return data[cursor..<(cursor + count)].reduce(0) { ($0 << 8) | UInt32($1) }
		}
		func name() -> String? {
			var labels: [String] = []
			while let count = number(1) {
				if count == 0 { return labels.joined(separator: ".") + "." }
				guard count <= 63, cursor + Int(count) <= data.count else { return nil }
				labels.append(String(decoding: data[cursor..<(cursor + Int(count))], as: UTF8.self))
				cursor += Int(count)
			}
			return nil
		}
		switch type {
		case .A, .AAAA:
			let family = type == .A ? AF_INET : AF_INET6
			guard data.count == (family == AF_INET ? 4 : 16) else { return nil }
			var text = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
			return data.withUnsafeBytes { bytes in
				guard inet_ntop(family, bytes.baseAddress, &text, socklen_t(text.count)) != nil else { return nil }
				return text.withUnsafeBufferPointer { $0.baseAddress.flatMap { String(validatingUTF8: $0) } }
			}
		case .CNAME, .NS, .PTR:
			return name()
		case .MX:
			guard let priority = number(2), let target = name() else { return nil }
			return "\(priority) \(target)"
		case .SRV:
			guard let priority = number(2), let weight = number(2), let port = number(2), let target = name() else { return nil }
			return "\(priority) \(weight) \(port) \(target)"
		case .SOA:
			guard let primary = name(), let mailbox = name(), let serial = number(4), let refresh = number(4),
				  let retry = number(4), let expire = number(4), let minimum = number(4) else { return nil }
			return "\(primary) \(mailbox) \(serial) \(refresh) \(retry) \(expire) \(minimum)"
		case .TXT:
			var values: [String] = []
			while cursor < data.count {
				guard let count = number(1), cursor + Int(count) <= data.count else { return nil }
				let text = String(decoding: data[cursor..<(cursor + Int(count))], as: UTF8.self)
				values.append(String(reflecting: text))
				cursor += Int(count)
			}
			return values.joined(separator: " ")
		case .CAA:
			guard let flags = number(1), let count = number(1), cursor + Int(count) <= data.count else { return nil }
			let tag = String(decoding: data[cursor..<(cursor + Int(count))], as: UTF8.self)
			let value = String(decoding: data[(cursor + Int(count))...], as: UTF8.self)
			return "\(flags) \(tag) \(String(reflecting: value))"
		}
	}
}
