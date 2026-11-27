import AppKit

enum FinderFolder {
	enum LookupError: LocalizedError {
		case permissionDenied, noWindow, nonFilesystem, unavailable

		var errorDescription: String? {
			switch self {
			case .permissionDenied: "Finder access was denied. Allow Riff-Raff to control Finder in System Settings → Privacy & Security → Automation."
			case .noWindow: "Open a Finder window to target its folder."
			case .nonFilesystem: "The front Finder window has no filesystem folder."
			case .unavailable: "Riff-Raff couldn’t read the front Finder window."
			}
		}
	}

	/// Finder prompts for Automation access when the first Apple event is sent.
	static func frontWindowDirectory() throws -> URL {
		let source = """
		tell application id "com.apple.finder"
			if (count of Finder windows) is 0 then return 0
			try
				return POSIX path of (target of front Finder window as alias)
			on error failure number errCode
				if errCode is -1700 or errCode is -1728 then return 1
				error failure number errCode
			end try
		end tell
		"""
		guard let script = NSAppleScript(source: source) else { throw LookupError.unavailable }
		var error: NSDictionary?
		let result = script.executeAndReturnError(&error)
		if let error {
			if (error[NSAppleScript.errorNumber] as? Int) == -1743 { throw LookupError.permissionDenied }
			throw LookupError.unavailable
		}
		guard let path = result.stringValue, path.hasPrefix("/") else {
			throw result.int32Value == 0 ? LookupError.noWindow : LookupError.nonFilesystem
		}
		var isDirectory: ObjCBool = false
		guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
			throw LookupError.nonFilesystem
		}
		return URL(fileURLWithPath: path, isDirectory: true)
	}
}
