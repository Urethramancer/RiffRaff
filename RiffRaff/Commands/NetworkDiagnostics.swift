import Darwin
import Foundation

nonisolated enum NetworkRequest: Equatable, Sendable {
	case interfaces(String)
	case localIP
	case publicIP
	case resolve(String)
	case dig(String, DNSRecordType)
	case whois(String)
	case ping(String)
	case ports
	case certificate(String, UInt16)
	case http(method: String, url: URL)
}

nonisolated struct PortBinding: Equatable, Hashable, Sendable {
	let pid: pid_t
	let process: String
	let address: String
	let port: UInt16
	let transport: String
	let family: String
	var identity: ProcessIdentity? = nil

	var id: String { "port:\(pid):\(transport):\(family):\(address):\(port)" }
}

nonisolated enum NetworkDiagnostics {
	enum Failure: LocalizedError {
		case message(String)
		var errorDescription: String? {
			switch self { case .message(let message): message }
		}
	}

	enum Result: Sendable {
		case preview(title: String, body: String, headers: String? = nil)
		case ports([PortBinding], warning: String?)
	}

	@concurrent static func run(_ request: NetworkRequest) async throws -> Result {
		switch request {
		case .interfaces(let filter):
			return .preview(title: "Network Interfaces", body: try interfaces(filter: filter, addressesOnly: false))
		case .localIP:
			return .preview(title: "Local IP Addresses", body: try interfaces(filter: "", addressesOnly: true))
		case .publicIP:
			let url = URL(string: "https://api64.ipify.org/")!
			let response = try await HTTPPreview.fetch(method: "GET", url: url, byteLimit: 128)
			let address = String(decoding: response.data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
			guard response.status == 200, !response.truncated, ipFamily(address) != nil else {
				throw Failure.message("ipify did not return a public IP address.")
			}
			return .preview(title: "Public IP via ipify", body: address)
		case .resolve(let host):
			return .preview(title: "DNS · \(host)", body: try await DNSDiagnostics.resolve(host))
		case .dig(let name, let type):
			return .preview(title: "DNS · \(name) · \(type.rawValue)", body: try await DNSDiagnostics.records(name, type: type))
		case .whois(let address):
			let result = try await BoundedCommand.run("/usr/bin/whois", arguments: [address])
			return .preview(title: "WHOIS · \(address)", body: formatWHOIS(result))
		case .ping(let host):
			let address = try await DNSDiagnostics.firstAddress(host)
			let executable = ipFamily(address) == AF_INET6 ? "/sbin/ping6" : "/sbin/ping"
			let result = try await BoundedCommand.run(executable, arguments: executable == "/sbin/ping6"
				? ["-n", "-c", "4", address] : ["-n", "-c", "4", "-W", "1500", address], timeout: .seconds(8), byteLimit: 16 * 1024,
				environment: ["LC_ALL": "C"])
			let suffix = result.timedOut ? "\nTimed out while waiting for the probes." : ""
			return .preview(title: "Ping · \(host)", body: result.text + suffix)
		case .ports:
			let result = try await BoundedCommand.run("/usr/sbin/lsof",
				arguments: ["-nP", "-i", "-FpcfPntT"], byteLimit: 512 * 1024)
			var identities: [pid_t: ProcessIdentity] = [:]
			let bindings = parsePorts(result.text).map { binding in
				var binding = binding
				binding.identity = identities[binding.pid] ?? ProcessIdentity.read(binding.pid)
				identities[binding.pid] = binding.identity
				return binding
			}
			let warning = result.timedOut ? "Port listing timed out. Showing partial results." :
				result.truncated ? "Port listing reached its output limit. Showing partial results." :
				result.status != 0 && result.status != 1 ? "macOS could not list local sockets." : nil
			return .ports(bindings, warning: warning)
		case .certificate(let host, let port):
			return .preview(title: "TLS · \(host):\(port)", body: try await CertificateInspector.inspect(host, port: port))
		case .http(let method, let url):
			let result = try await HTTPPreview.fetch(method: method, url: url)
			return .preview(title: "\(method) · HTTP \(result.status) · \(result.elapsed.formatted(.number.precision(.fractionLength(2))))s",
				body: result.body, headers: result.headers)
		}
	}

	static func ipFamily(_ value: String) -> Int32? {
		let address = value.split(separator: "%", maxSplits: 1, omittingEmptySubsequences: false)
		var v4 = in_addr()
		var v6 = in6_addr()
		if address.count == 1, inet_pton(AF_INET, value, &v4) == 1 { return AF_INET }
		if let host = address.first, inet_pton(AF_INET6, String(host), &v6) == 1 { return AF_INET6 }
		return nil
	}

	static func numericAddress(_ address: UnsafePointer<sockaddr>) -> String? {
		var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
		guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
			nil, 0, NI_NUMERICHOST) == 0 else { return nil }
		return host.withUnsafeBufferPointer { $0.baseAddress.flatMap { String(validatingUTF8: $0) } }
	}

	static func formatWHOIS(_ output: BoundedCommand.Output) -> String {
		var text = output.text.trimmingCharacters(in: .whitespacesAndNewlines)
		if text.isEmpty { text = "The WHOIS client returned no output." }
		if output.timedOut { text += "\n\nWHOIS request timed out." }
		else if output.status != 0 { text += "\n\nWHOIS client exited with status \(output.status)." }
		if output.truncated { text += "\n\nOutput limit reached." }
		return text
	}

	static func parsePorts(_ output: String) -> [PortBinding] {
		var pid: pid_t?
		var process = ""
		var endpoint = ""
		var family = ""
		var transport = ""
		var listening = false
		var ports = Set<PortBinding>()
		func addSocket() {
			guard let pid, transport == "UDP" || (transport == "TCP" && listening) else { return }
			let local = endpoint.components(separatedBy: "->")[0]
			guard let separator = local.lastIndex(of: ":"), let port = UInt16(local[local.index(after: separator)...]),
				  port > 0 else { return }
			let address = String(local[..<separator]).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
			ports.insert(PortBinding(pid: pid, process: process, address: address, port: port,
				transport: transport, family: family))
		}
		for field in output.split(whereSeparator: \.isNewline) {
			let value = String(field.dropFirst())
			switch field.first {
			case "p", "f":
				addSocket()
				endpoint = ""
				family = ""
				transport = ""
				listening = false
				if field.first == "p" { pid = pid_t(value); process = "" }
			case "c": process = value
			case "P": transport = value
			case "t": family = value
			case "n": endpoint = value
			case "T": listening = listening || value == "ST=LISTEN"
			default: break
			}
		}
		addSocket()
		return ports.sorted {
			if $0.port != $1.port { return $0.port < $1.port }
			return $0.id < $1.id
		}
	}

	private static func interfaces(filter: String, addressesOnly: Bool) throws -> String {
		var head: UnsafeMutablePointer<ifaddrs>?
		guard getifaddrs(&head) == 0, let head else { throw Failure.message("macOS could not list network interfaces.") }
		defer { freeifaddrs(head) }
		var interfaces: [String: (state: String, addresses: Set<String>)] = [:]
		var current: UnsafeMutablePointer<ifaddrs>? = head
		while let node = current {
			let interface = node.pointee
			current = interface.ifa_next
			let name = String(cString: interface.ifa_name)
			let flags = interface.ifa_flags
			let state = flags & UInt32(IFF_UP) == 0 ? "Down" :
				flags & UInt32(IFF_RUNNING) == 0 ? "Up · inactive" : "Up"
			interfaces[name, default: (state, [])].state = state
			guard let address = interface.ifa_addr,
				address.pointee.sa_family == AF_INET || address.pointee.sa_family == AF_INET6,
				let value = numericAddress(address) else { continue }
			let label = address.pointee.sa_family == AF_INET6 ? "IPv6" : "IPv4"
			interfaces[name]?.addresses.insert("\(label)  \(value)")
		}
		let lines = interfaces.keys.sorted().compactMap { name -> String? in
			guard let interface = interfaces[name], !addressesOnly || !interface.addresses.isEmpty else { return nil }
			let heading = addressesOnly ? name : "\(name)  •  \(interface.state)"
			let values = interface.addresses.sorted()
			let text = ([heading] + values).joined(separator: "\n  ")
			return filter.isEmpty || text.localizedCaseInsensitiveContains(filter) ? text : nil
		}
		return lines.isEmpty ? "No matching interfaces." : lines.joined(separator: "\n\n")
	}
}
