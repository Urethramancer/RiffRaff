import AppKit

enum NetworkToolQuery {
	static let commands: [(name: String, title: String, hint: String, symbol: String)] = [
		("network", "Network Interfaces", "List interface state and local addresses", "network"),
		("ip", "IP Addresses", "Show local addresses or use ipify to check your public IP", "network"),
		("dns", "Resolve a Host or IP", "Resolve a hostname or perform a reverse lookup", "magnifyingglass"),
		("dig", "DNS Records", "Query a record type and show its TTL", "magnifyingglass"),
		("whois", "WHOIS for an IP", "Look up IP registration", "network"),
		("ping", "Ping a Host or IP", "Send four probes to one destination", "waveform.path"),
		("ports", "Local Ports", "List local TCP listeners and UDP bindings", "network"),
		("cert", "TLS Certificate", "Inspect the peer certificate chain and trust", "lock.shield"),
		("http", "HTTP Preview", "Make a GET or HEAD request and inspect the first response", "globe")
	]

	static func items(command: String, argument: String, ports: [PortBinding]?) -> [LauncherItem]? {
		guard let tool = commands.first(where: { $0.name == command }) else { return nil }
		func row(_ title: String, _ subtitle: String, _ request: NetworkRequest? = nil, id: String? = nil) -> LauncherItem {
			LauncherItem(id: id ?? "network:\(command)", kind: .utility(request.map(UtilityAction.network) ?? .informational),
				title: title, subtitle: subtitle, url: nil, uti: nil, score: 0,
				icon: NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil) ?? NSImage())
		}
		switch command {
		case "network":
			return [row(tool.title, "↩ List interfaces" + (argument.isEmpty ? "" : " matching \(argument)"), .interfaces(argument))]
		case "ip":
			guard argument.isEmpty else { return [row(tool.title, "Use @ip without arguments.")] }
			return [row("Local IP Addresses", "↩ Show addresses on this Mac", .localIP),
				row("Public IP via ipify", "↩ Send a request to api64.ipify.org", .publicIP, id: "network:public-ip")]
		case "dns", "ping":
			guard isHost(argument) else { return [row(tool.title, "Use @\(command) <host-or-IP>.")] }
			return [row("\(tool.title) · \(argument)", "↩ \(tool.hint)", command == "dns" ? .resolve(argument) : .ping(argument))]
		case "dig":
			let tokens = argument.split(whereSeparator: \.isWhitespace).map(String.init)
			guard let name = tokens.first, isHost(name), tokens.count <= 2 else {
				return [row(tool.title, "Use @dig <name> [type]. The default is A.")]
			}
			let types = DNSRecordType.allCases
			if tokens.count == 2 {
				guard let type = DNSRecordType(rawValue: tokens[1].uppercased()) else {
					return [row(tool.title, "Choose \(types.map(\.rawValue).joined(separator: ", ")).")]
				}
				return [row("\(type.rawValue) Records · \(name)", "↩ Query the macOS DNS service", .dig(name, type))]
			}
			return types.map {
				row("\($0.rawValue) Records · \(name)", "↩ Query the macOS DNS service", .dig(name, $0), id: "network:dig:\($0.rawValue)")
			}
		case "whois":
			guard NetworkDiagnostics.ipFamily(argument) != nil, !argument.contains("%") else {
				return [row(tool.title, "Use @whois <IPv4 or IPv6 address>.")]
			}
			return [row("WHOIS · \(argument)", "↩ Run the macOS WHOIS client", .whois(argument))]
		case "ports":
			let action = row(ports == nil ? tool.title : "Refresh Local Ports",
				ports == nil ? "↩ List local TCP listeners and UDP bindings" : "↩ Rescan local sockets", .ports)
			guard let ports else { return [action] }
			let matching = ports.filter { binding in
				argument.isEmpty || [binding.process, binding.address, String(binding.port), binding.transport, binding.family, String(binding.pid)]
					.contains(where: { $0.localizedCaseInsensitiveContains(argument) })
			}
			let icon = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil) ?? NSImage()
			let rows = matching.map { binding in
				let address = binding.address.contains(":") ? "[\(binding.address)]" : binding.address
				return LauncherItem(id: binding.id, kind: .utility(.inspectPort(binding)),
					title: "\(binding.transport) · \(address):\(binding.port)",
					subtitle: "\(binding.process)  •  PID \(binding.pid)  •  \(binding.family)",
					url: nil, uti: nil, score: 0, icon: icon)
			}
			return rows.isEmpty ? [row("No matching local ports", "Only sockets visible to this user are shown.", id: "network:no-ports"), action]
				: rows + [action]
		case "cert":
			guard let (host, port) = tlsEndpoint(argument) else {
				return [row(tool.title, "Use @cert <host[:port]>. The default port is 443.")]
			}
			let endpoint = host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
			return [row("TLS Certificate · \(endpoint)", "↩ Connect and evaluate the peer certificate", .certificate(host, port))]
		case "http":
			let tokens = argument.split(maxSplits: 1, whereSeparator: \.isWhitespace).map(String.init)
			let first = tokens.first?.uppercased()
			let method = first == "HEAD" ? "HEAD" : "GET"
			let value = (first == "HEAD" || first == "GET") ? (tokens.count == 2 ? tokens[1] : "") : argument
			guard let url = httpURL(value) else { return [row(tool.title, "Use @http [GET|HEAD] <http:// or https:// URL>.")] }
			return [row("\(method) · \(url.host ?? "")", "↩ Request the first response", .http(method: method, url: url))]
		default:
			return nil
		}
	}

	static func httpURL(_ value: String) -> URL? {
		guard !value.contains(where: { $0.isWhitespace || $0.isNewline }),
			let components = URLComponents(string: value), let scheme = components.scheme?.lowercased(),
			["http", "https"].contains(scheme), let host = components.host, !host.isEmpty,
			components.user == nil, components.password == nil else { return nil }
		return components.url
	}

	private static func isHost(_ value: String) -> Bool {
		guard !value.isEmpty, value.utf8.count <= 253, value.first != "-" else { return false }
		if NetworkDiagnostics.ipFamily(value) != nil {
			return value.unicodeScalars.allSatisfy {
				CharacterSet.alphanumerics.contains($0) || ":.%_-".unicodeScalars.contains($0)
			}
		}
		return value.unicodeScalars.allSatisfy {
			CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0)
		}
	}

	static func tlsEndpoint(_ value: String) -> (String, UInt16)? {
		if value.first == "[", let end = value.firstIndex(of: "]") {
			let host = String(value[value.index(after: value.startIndex)..<end])
			let suffix = value[value.index(after: end)...]
			guard isHost(host), NetworkDiagnostics.ipFamily(host) == AF_INET6 else { return nil }
			if suffix.isEmpty { return (host, 443) }
			guard suffix.first == ":", let port = UInt16(suffix.dropFirst()), port > 0 else { return nil }
			return (host, port)
		}
		if isHost(value) { return (value, 443) }
		let parts = value.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
		guard parts.count == 2, isHost(parts[0]), let port = UInt16(parts[1]), port > 0 else { return nil }
		return (parts[0], port)
	}
}
