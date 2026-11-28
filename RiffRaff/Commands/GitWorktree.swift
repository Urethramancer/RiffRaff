import Foundation

nonisolated enum GitView: String, CaseIterable, Sendable {
	case status, diff, log, branches

	var title: String {
		switch self {
		case .status: "Git Status"
		case .diff: "Git Diff"
		case .log: "Git Log"
		case .branches: "Git Branches"
		}
	}
}

nonisolated enum GitWorktree {
	struct Preview: Sendable {
		let root: URL
		let text: String
	}

	private static let environment = [
		"PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
		"LC_ALL": "C",
		"GIT_CONFIG_NOSYSTEM": "1",
		"GIT_CONFIG_GLOBAL": "/dev/null",
		"GIT_ATTR_NOSYSTEM": "1",
		"GIT_NO_LAZY_FETCH": "1",
		"GIT_OPTIONAL_LOCKS": "0",
		"GIT_TERMINAL_PROMPT": "0",
		"GIT_ALLOW_PROTOCOL": "",
	]

	@concurrent static func root(for target: URL) async throws -> URL {
		try Task.checkCancellation()
		var isDirectory: ObjCBool = false
		guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory) else {
			throw DeveloperToolError.message("The selected Git path does not exist.")
		}
		let containingDirectory = isDirectory.boolValue ? target : target.deletingLastPathComponent()
		let directory = containingDirectory.resolvingSymlinksInPath()
		let result = try await git(["rev-parse", "--show-toplevel"], at: directory, byteLimit: 16 * 1024)
		if result.timedOut { throw DeveloperToolError.message("Finding the Git worktree timed out.") }
		guard result.status == 0, !result.truncated, result.text.hasPrefix("/") else {
			throw DeveloperToolError.message("No Git worktree is available for this path.")
		}
		let path = result.text.hasSuffix("\n") ? String(result.text.dropLast()) : result.text
		return URL(fileURLWithPath: path, isDirectory: true)
	}

	@concurrent static func inspect(_ view: GitView, target: URL) async throws -> Preview {
		let root = try await root(for: target)
		let text: String
		switch view {
		case .status:
			let filters = try await neutralisedFilters(at: root)
			let result = try await git(["status", "--short", "--branch", "--untracked-files=normal", "--ignore-submodules=all"],
				at: root, overrides: filters)
			text = try render(result, empty: "Working tree is clean.")
		case .diff:
			let filters = try await neutralisedFilters(at: root)
			let arguments = ["diff", "--no-color", "--no-ext-diff", "--no-textconv", "--ignore-submodules=all"]
			let staged = try await git(arguments + ["--cached", "--"], at: root, overrides: filters, byteLimit: 128 * 1024)
			let unstaged = try await git(arguments + ["--"], at: root, overrides: filters, byteLimit: 128 * 1024)
			let stagedText = try render(staged, empty: "No staged changes.")
			let unstagedText = try render(unstaged, empty: "No unstaged changes.")
			text = "Staged changes\n\n\(stagedText)\n\nUnstaged changes\n\n\(unstagedText)"
		case .log:
			let head = try await git(["rev-parse", "--verify", "--quiet", "HEAD"], at: root, byteLimit: 256)
			if head.timedOut { throw DeveloperToolError.message("Reading Git HEAD timed out.") }
			guard head.status == 0 else { return Preview(root: root, text: "No commits on this branch.") }
			let result = try await git(["log", "-n", "30", "--no-color", "--no-notes", "--no-show-signature",
				"--date=short", "--format=%h  %ad  %s", "HEAD", "--"], at: root)
			text = try render(result, empty: "No commits on this branch.")
		case .branches:
			let result = try await git(["for-each-ref", "--sort=refname",
				"--format=%(HEAD) %(refname:short)  %(objectname:short)  %(upstream:short)", "refs/heads", "refs/remotes"], at: root)
			text = try render(result, empty: "No branches have been committed yet.")
		}
		return Preview(root: root, text: text)
	}

	private static func git(
		_ arguments: [String], at directory: URL, overrides: [(key: String, value: String)] = [], byteLimit: Int = 256 * 1024
	) async throws -> BoundedCommand.Output {
		let base = ["--no-pager", "--no-optional-locks", "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null",
			"-c", "core.excludesFile=/dev/null", "-c", "core.attributesFile=/dev/null",
			"-c", "status.submoduleSummary=false", "-c", "color.ui=false"]
		var variables = environment
		variables["GIT_CONFIG_COUNT"] = String(overrides.count)
		for (index, entry) in overrides.enumerated() {
			variables["GIT_CONFIG_KEY_\(index)"] = entry.key
			variables["GIT_CONFIG_VALUE_\(index)"] = entry.value
		}
		return try await BoundedCommand.run("/usr/bin/git", arguments: base + arguments,
			directory: directory, timeout: .seconds(5), byteLimit: byteLimit, environment: variables)
	}

	private static func neutralisedFilters(at root: URL) async throws -> [(key: String, value: String)] {
		// Status and diff can invoke clean filters. Read only keys and disable the drivers for this invocation.
		let config = try await git(["config", "--includes", "--null", "--name-only", "--get-regexp", "^filter\\..*\\.(clean|smudge|process|required)$"],
			at: root, byteLimit: 32 * 1024)
		guard !config.timedOut, !config.truncated, config.status == 0 || config.status == 1 else {
			throw DeveloperToolError.message("Git could not check the worktree’s filter settings.")
		}
		if config.status == 1 { return [] }
		return Set(config.text.split(separator: "\0")).sorted().map { key in
			(String(key), key.hasSuffix(".required") ? "false" : "")
		}
	}

	private static func render(_ result: BoundedCommand.Output, empty: String) throws -> String {
		if result.timedOut { throw DeveloperToolError.message("The Git inspection timed out.") }
		guard result.status == 0 else { throw DeveloperToolError.message("Git could not inspect the worktree (status \(result.status)).") }
		let text = result.text.hasSuffix("\n") ? String(result.text.dropLast()) : result.text
		if result.truncated { return text + "\n\nGit output limit reached." }
		return text.isEmpty ? empty : text
	}
}
