import Foundation

nonisolated enum MacShortcuts {
	static let commands: [String] = ["lock", "desktop", "hidden", "dark", "light", "focus"]

	static func key(command: String, argument: String = "") -> String {
		command == "focus" && !argument.isEmpty ? "focus:" + argument.lowercased() : command
	}

	static func name(for key: String, mappings: [String: String]) -> String? {
		guard let value = mappings[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
		return value
	}

	@concurrent static func run(_ shortcut: String) async throws {
		let output = try await BoundedCommand.run("/usr/bin/shortcuts", arguments: ["run", "--", shortcut],
			timeout: .seconds(60), byteLimit: 16 * 1024)
		if output.timedOut { throw SystemHealth.Failure.message("The Shortcut did not finish within 60 seconds.") }
		guard output.status == 0 else {
			// Shortcuts can return arbitrary user data on stdout. Report the status without repeating it.
			throw SystemHealth.Failure.message("The Shortcut failed (status \(output.status)). Check its name and permissions in Shortcuts.")
		}
	}

	@concurrent static func requireFinderWindow() async throws {
		let script = """
		tell application id "com.apple.finder"
			activate
			if (count of Finder windows) is 0 then return "no-window"
			return "ready"
		end tell
		"""
		let output = try await BoundedCommand.run("/usr/bin/osascript", arguments: ["-e", script],
			timeout: .seconds(60), byteLimit: 4096)
		try checkFinderResult(output)
	}

	static func checkFinderResult(_ output: BoundedCommand.Output) throws {
		if output.timedOut { throw SystemHealth.Failure.message("Timed out waiting for Finder or the Automation prompt.") }
		let result = output.text.trimmingCharacters(in: .whitespacesAndNewlines)
		if output.status == 0 && result == "ready" { return }
		if output.status == 0 && result == "no-window" {
			throw SystemHealth.Failure.message("Open a Finder window before running @hidden.")
		}
		if output.status != 0 && result.contains("(-1743)") { throw FinderFolder.LookupError.permissionDenied }
		throw SystemHealth.Failure.message("Riff-Raff couldn’t verify the front Finder window.")
	}
}
