import AppKit

nonisolated enum TextToolRequest: Equatable, Sendable {
	case password(PasswordSpec)
	case regex(RegexEngine, String)
	case diff(URL)
}

enum TextToolQuery {
	static let commands: [(name: String, title: String, hint: String, symbol: String)] = [
		("password", "Generate a Password", "Copy a secure password or passphrase", "key"),
		("color", "Colour Formats", "Show a swatch and copy HEX, RGB or HSL", "paintpalette"),
		("colour", "Colour Formats", "Show a swatch and copy HEX, RGB or HSL", "paintpalette"),
		("convert", "Convert Units", "Convert temperature, length, mass, volume or speed", "arrow.left.arrow.right"),
		("regex", "Test a Regular Expression", "Test ICU or ERE patterns against clipboard text", "text.magnifyingglass"),
		("diff", "Diff File Against Clipboard", "Compare a UTF-8 file with clipboard text", "doc.text.magnifyingglass"),
	]

	static func items(command: String, argument: String, rawQuery: String, directory: @autoclosure () -> URL) -> [LauncherItem]? {
		guard let tool = commands.first(where: { $0.name == command }) else { return nil }
		let icon = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil) ?? NSImage()
		func row(_ id: String, _ title: String, _ subtitle: String, _ action: UtilityAction = .informational) -> LauncherItem {
			LauncherItem(id: "text:\(id)", kind: .utility(action), title: title, subtitle: subtitle,
				url: nil, uti: nil, score: 0, icon: icon)
		}
		switch command {
		case "password":
			guard let spec = PasswordSpec(argument) else {
				return [row(command, tool.title, "Use @password [length|cN], with 1–1,024 characters or 1–32 words.")]
			}
			let subtitle = switch spec {
			case .characters(let count): "↩ Copy \(count)-character password"
			case .words(let count): "↩ Copy \(count) random words joined by hyphens"
			}
			return [row(command, tool.title, subtitle, .textTool(.password(spec)))]
		case "color", "colour":
			guard let colour = ColourValue.parse(argument) else {
				return [row(command, tool.title, "Enter a HEX, RGB or HSL value, such as #36AF83 or rgb(54, 175, 131).")]
			}
			return [("HEX", colour.hex), ("RGB", colour.rgb), ("HSL", colour.hsl)].map { label, value in
				row("colour:\(label)", value, "↩ Copy \(label)", .copyToolText(value, colour: colour))
			}
		case "convert":
			guard let result = UnitConversions.convert(argument) else {
				return [row(command, tool.title, "Use @convert <value> <from> to <to>, such as @convert 100 km to miles.")]
			}
			return [row(command, result, "↩ Copy converted value", .copyToolText(result, colour: nil))]
		case "regex":
			let (engine, pattern) = regexInput(rawQuery)
			guard !pattern.isEmpty else {
				return [row(command, tool.title, "Use @regex [icu|ere] <pattern>. ICU is the default.")]
			}
			return [row(command, "\(engine.title) Regex", "↩ Test clipboard text and show captures",
				.textTool(.regex(engine, pattern)))]
		case "diff":
			guard let url = ConversionToolQuery.fileURL(for: argument, relativeTo: directory()) else {
				return [row(command, tool.title, "Use @diff <file> or select a file and press ⌘⇧E.")]
			}
			return [diffItem(url)]
		default:
			return nil
		}
	}

	static func diffItem(_ file: URL) -> LauncherItem {
		LauncherItem(id: "text:diff", kind: .utility(.textTool(.diff(file))),
			title: "Diff File Against Clipboard", subtitle: file.path, url: file, uti: nil, score: 0,
			icon: NSImage(systemSymbolName: "doc.text.magnifyingglass", accessibilityDescription: nil) ?? NSImage())
	}

	static func regexInput(_ query: String) -> (RegexEngine, String) {
		let command = query.drop(while: \.isWhitespace)
		guard let delimiter = command.firstIndex(where: \.isWhitespace) else { return (.icu, "") }
		let argument = command[command.index(after: delimiter)...]
		let front = argument.drop(while: \.isWhitespace)
		let token = front.prefix { !$0.isWhitespace }
		if let engine = RegexEngine(rawValue: token.lowercased()) {
			let rest = front.dropFirst(token.count)
			return (engine, rest.isEmpty ? "" : String(rest.dropFirst()))
		}
		return (.icu, String(argument))
	}
}
