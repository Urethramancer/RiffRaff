import AppKit

nonisolated enum DeveloperAction: Equatable, Sendable {
	case git(GitView, URL)
	case gitTerminal(URL)
	case ssh(SSHDestination)
	case manual(ManualPage)
}

enum DeveloperToolQuery {
	static let commands: [(name: String, title: String, hint: String, symbol: String)] = [
		("git", "Git Worktree", "Inspect local status, diff, log or branches", "point.3.connected.trianglepath.dotted"),
		("ssh", "Open SSH in Terminal", "Connect to a selected host or SSH alias", "terminal"),
		("which", "Find an Executable", "Show the first match in the configured PATH", "magnifyingglass"),
		("man", "Manual Page", "Read a local manual page", "book.closed"),
	]

	static func items(
		command: String, argument: String, directory: @autoclosure () -> URL, selectedTarget: URL?,
		history: @autoclosure () -> [SSHDestination], which: @autoclosure () -> (url: URL?, loading: Bool)
	) -> [LauncherItem]? {
		guard let tool = commands.first(where: { $0.name == command }) else { return nil }
		let icon = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil) ?? NSImage()
		func row(_ id: String, _ title: String, _ subtitle: String, _ action: UtilityAction = .informational, url: URL? = nil) -> LauncherItem {
			LauncherItem(id: "dev:\(id)", kind: .utility(action), title: title, subtitle: subtitle,
				url: url, uti: nil, score: 0, icon: icon)
		}
		switch command {
		case "git":
			let parts = argument.split(maxSplits: 1, whereSeparator: \.isWhitespace)
			let view = parts.first.flatMap { GitView(rawValue: $0.lowercased()) }
			let input = view != nil ? (parts.count == 2 ? String(parts[1]) : "") : argument
			let target: URL?
			if input.isEmpty { target = selectedTarget ?? directory() }
			else { target = ConversionToolQuery.fileURL(for: input, relativeTo: directory()) }
			guard let target else { return [row(command, tool.title, "Use @git [status|diff|log|branches] [path].")] }
			let views = view.map { [$0] } ?? GitView.allCases
			let items = views.map {
				row("git:\($0.rawValue)", $0.title, target.path, .developer(.git($0, target)))
			}
			return items + [row("git:terminal", "Open Terminal", "Open the worktree root in Terminal", .developer(.gitTerminal(target)))]
		case "ssh":
			let destinations: [SSHDestination]
			if argument.isEmpty {
				destinations = history()
			} else {
				guard let destination = SSHDestination(argument) else {
					return [row(command, tool.title, "Use @ssh [user@]host[:port]. Bracket IPv6 addresses when adding a port.")]
				}
				destinations = [destination]
			}
			if destinations.isEmpty {
				return [row(command, tool.title, "Enter a host or SSH alias, with an optional user and port.")]
			}
			return destinations.map {
				row("ssh:\($0.label)", $0.label, "↩ Connect in Terminal", .developer(.ssh($0)))
			}
		case "which":
			guard !argument.isEmpty, !argument.contains("/"), !argument.utf8.contains(0) else {
				return [row(command, tool.title, "Use @which <executable>.")]
			}
			let result = which()
			guard let url = result.url else {
				return [row(command, result.loading ? "Indexing PATH…" : "Executable not found", argument)]
			}
			return [row("which:\(url.path)", argument, url.path, .whichResult(url), url: url)]
		case "man":
			guard let page = ManualPage(argument) else { return [row(command, tool.title, "Use @man [section] <page>.")] }
			return [row(command, page.label, "↩ Load the local manual page", .developer(.manual(page)))]
		default:
			return nil
		}
	}
}
