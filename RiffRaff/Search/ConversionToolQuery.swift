import AppKit

/// Builds runnable tool rows without reading files or inspecting the clipboard.
enum ConversionToolQuery {
	static let commands: [(name: String, title: String, hint: String, symbol: String)] = [
		("uuid", "Generate UUID", "Copy a new UUID and replace the command", "number"),
		("hash", "Hash a File", "SHA-256 or SHA-512", "number"),
		("base64", "Base64 File Conversion", "Encode or decode a file", "doc.zipper"),
		("urlencode", "URL Component Conversion", "Percent-encode or decode text", "link"),
		("json", "JSON Conversion", "Format or compact JSON", "curlybraces"),
		("timestamp", "Convert a Timestamp", "Convert between UNIX seconds and dates", "clock")
	]

	static func items(command: String, argument: String, directory: @autoclosure () -> URL, selectedFile: URL?) -> [LauncherItem]? {
		let parts = argument.split(maxSplits: 1, whereSeparator: \.isWhitespace)
		let first = parts.first?.lowercased() ?? ""
		let remainder = parts.count > 1 ? String(parts[1]) : ""
		func fileSource(_ value: String) -> ConversionRequest.Source? {
			fileURL(for: value, relativeTo: directory()).map(ConversionRequest.Source.file)
		}
		func source(_ value: String) -> ConversionRequest.Source {
			value.isEmpty ? .clipboard : .text(value)
		}

		switch command {
		case "uuid":
			return argument.isEmpty ? [item(.uuid, source: .none)] : [hint("Use @uuid without arguments.")]
		case "hash":
			let algorithm = first == "sha512" ? ConversionRequest.Operation.sha512 : .sha256
			let path = (first == "sha256" || first == "sha512") ? remainder : argument
			return fileSource(path).map { [item(algorithm, source: $0)] }
				?? [hint("Use @hash [sha256|sha512] <file> or press ⌘⇧E on a selected file.")]
		case "base64":
			let mode = first == "decode" ? ConversionRequest.Operation.base64Decode : .base64Encode
			let path = (first == "encode" || first == "decode") ? remainder : argument
			return fileSource(path).map { [item(mode, source: $0)] }
				?? [hint("Use @base64 [encode|decode] <file> or press ⌘⇧E on a selected file.")]
		case "urlencode":
			let mode = first == "decode" ? ConversionRequest.Operation.urlDecode : .urlEncode
			let text = (first == "encode" || first == "decode") ? remainder : argument
			let primary = item(mode, source: source(text))
			return argument.isEmpty ? [primary, item(.urlDecode, source: .clipboard)] : [primary]
		case "json":
			let mode = first == "compact" ? ConversionRequest.Operation.jsonCompact : .jsonFormat
			let text = (first == "format" || first == "compact") ? remainder : argument
			let primary = item(mode, source: source(text))
			return argument.isEmpty ? [primary, item(.jsonCompact, source: .clipboard)] : [primary]
		case "timestamp":
			return [item(.timestamp, source: source(argument))]
		case "file":
			guard let selectedFile else { return [hint("Select a file and press ⌘⇧E to open File Tools.")] }
			let operations: [ConversionRequest.Operation] = [.sha256, .sha512, .base64Encode, .base64Decode]
			let available = operations.map { item($0, source: .file(selectedFile)) } + [TextToolQuery.diffItem(selectedFile)]
			let matching = available.filter { argument.isEmpty || FuzzyMatcher.score(query: argument, candidate: $0.title) != nil }
			return matching.isEmpty ? [hint("Filter by SHA-256, SHA-512, Encode Base64, Decode Base64, or Diff.")] : matching
		default:
			return nil
		}
	}

	static func fileURL(for value: String, relativeTo directory: @autoclosure () -> URL) -> URL? {
		guard !value.isEmpty else { return nil }
		let quoted = value.count >= 2 && (value.first == "\"" || value.first == "'") && value.last == value.first
		let path = quoted ? String(value.dropFirst().dropLast()) : value
		guard !path.isEmpty, !path.utf8.contains(0) else { return nil }
		let expanded = (path as NSString).expandingTildeInPath
		return URL(fileURLWithPath: expanded, relativeTo: directory()).standardizedFileURL
	}

	private static func item(_ operation: ConversionRequest.Operation, source: ConversionRequest.Source) -> LauncherItem {
		let subtitle: String
		switch source {
		case .none: subtitle = "Copy a new UUID and replace the command"
		case .text: subtitle = "Convert typed text and copy the result"
		case .clipboard: subtitle = "Convert clipboard text and copy the result"
		case .file(let url): subtitle = url.path
		}
		return LauncherItem(id: "tool:\(operation.rawValue)", kind: .utility(.conversion(ConversionRequest(operation: operation, source: source))),
			title: operation.title, subtitle: subtitle, url: nil, uti: nil, score: 0,
			icon: NSImage(systemSymbolName: "wrench.and.screwdriver", accessibilityDescription: nil) ?? NSImage())
	}

	private static func hint(_ subtitle: String) -> LauncherItem {
		LauncherItem(id: "tool:hint", kind: .utility(.informational), title: "File and Text Tools", subtitle: subtitle,
			url: nil, uti: nil, score: 0, icon: NSImage(systemSymbolName: "info.circle", accessibilityDescription: nil) ?? NSImage())
	}
}
