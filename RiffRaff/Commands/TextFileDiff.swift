import Darwin
import Foundation

nonisolated enum TextToolError: LocalizedError {
	case message(String)

	var errorDescription: String? {
		switch self { case .message(let message): message }
	}
}

nonisolated enum BoundedTextFile {
	static func read(_ url: URL, limit: Int) throws -> String {
		try Task.checkCancellation()
		let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
		guard fd >= 0 else { throw TextToolError.message("Riff-Raff couldn’t open the file.") }
		defer { close(fd) }
		var info = stat()
		guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
			throw TextToolError.message("Choose a regular file.")
		}
		guard info.st_size <= limit else { throw limitError(limit) }

		var buffer = [UInt8](repeating: 0, count: 16 * 1024)
		var data = Data()
		while true {
			try Task.checkCancellation()
			let count = Darwin.read(fd, &buffer, min(buffer.count, limit + 1 - data.count))
			if count == 0 { break }
			if count < 0, errno == EINTR { continue }
			guard count > 0 else { throw TextToolError.message("Riff-Raff couldn’t read the file.") }
			data.append(contentsOf: buffer.prefix(count))
			guard data.count <= limit else { throw limitError(limit) }
		}
		guard String(data: data, encoding: .utf8) != nil else {
			throw TextToolError.message("The file must contain valid UTF-8.")
		}
		return String(decoding: data, as: UTF8.self)
	}

	private static func limitError(_ limit: Int) -> TextToolError {
		.message("The file exceeds \(limit / 1024) KiB.")
	}
}

nonisolated enum TextFileDiff {
	static let byteLimit = 256 * 1024
	static let lineLimit = 2000

	private struct Line: Equatable {
		let text: String
		let terminated: Bool

		static func == (lhs: Self, rhs: Self) -> Bool {
			lhs.terminated == rhs.terminated && lhs.text.utf8.elementsEqual(rhs.text.utf8)
		}
	}

	private struct Edit {
		let marker: Character
		let line: Line
	}

	@concurrent static func compare(_ url: URL, clipboard: String) async throws -> String {
		guard clipboard.utf8.count <= byteLimit else {
			throw TextToolError.message("The clipboard exceeds \(byteLimit / 1024) KiB.")
		}
		let original = try BoundedTextFile.read(url, limit: byteLimit)
		return try unified(original: original, clipboard: clipboard, label: url.lastPathComponent)
	}

	static func unified(original: String, clipboard: String, label: String) throws -> String {
		let old = lines(original)
		let new = lines(clipboard)
		guard old.count <= lineLimit, new.count <= lineLimit else {
			throw TextToolError.message("Each side of the diff must contain at most \(lineLimit) lines.")
		}
		try Task.checkCancellation()
		let changes = new.difference(from: old)
		if changes.isEmpty { return "The file and clipboard text are identical." }
		try Task.checkCancellation()

		var removed = Set<Int>()
		var inserted = Set<Int>()
		for change in changes {
			switch change {
			case .remove(let index, _, _): removed.insert(index)
			case .insert(let index, _, _): inserted.insert(index)
			}
		}
		var edits: [Edit] = []
		var oldIndex = 0
		var newIndex = 0
		while oldIndex < old.count || newIndex < new.count {
			if removed.contains(oldIndex) {
				edits.append(Edit(marker: "-", line: old[oldIndex]))
				oldIndex += 1
			} else if inserted.contains(newIndex) {
				edits.append(Edit(marker: "+", line: new[newIndex]))
				newIndex += 1
			} else {
				edits.append(Edit(marker: " ", line: old[oldIndex]))
				oldIndex += 1
				newIndex += 1
			}
		}

		let label = label.contains(where: { $0.isNewline || $0.isWhitespace && $0 != " " }) ? String(reflecting: label) : label
		var output = "--- \(label)\n+++ Clipboard\n"
		var oldBefore = [0]
		var newBefore = [0]
		var hunks: [Range<Int>] = []
		for (index, edit) in edits.enumerated() {
			oldBefore.append(oldBefore[index] + (edit.marker == "+" ? 0 : 1))
			newBefore.append(newBefore[index] + (edit.marker == "-" ? 0 : 1))
			guard edit.marker != " " else { continue }
			let bounds = max(0, index - 3)..<min(edits.count, index + 4)
			if let previous = hunks.last, bounds.lowerBound <= previous.upperBound {
				hunks[hunks.count - 1] = previous.lowerBound..<max(previous.upperBound, bounds.upperBound)
			} else {
				hunks.append(bounds)
			}
		}
		for hunk in hunks {
			try Task.checkCancellation()
			let oldCount = oldBefore[hunk.upperBound] - oldBefore[hunk.lowerBound]
			let newCount = newBefore[hunk.upperBound] - newBefore[hunk.lowerBound]
			let oldStart = oldBefore[hunk.lowerBound] + (oldCount > 0 ? 1 : 0)
			let newStart = newBefore[hunk.lowerBound] + (newCount > 0 ? 1 : 0)
			output += "@@ -\(oldStart),\(oldCount) +\(newStart),\(newCount) @@\n"
			for edit in edits[hunk] {
				output += "\(edit.marker)\(edit.line.text)\n"
				if !edit.line.terminated { output += "\\ No newline at end of file\n" }
			}
		}
		return output
	}

	private static func lines(_ text: String) -> [Line] {
		if text.isEmpty { return [] }
		let terminated = text.utf8.last == 10
		var pieces = text.utf8.split(separator: 10, omittingEmptySubsequences: false)
		if terminated { pieces.removeLast() }
		return pieces.enumerated().map { index, bytes in
			Line(text: String(decoding: bytes, as: UTF8.self), terminated: terminated || index < pieces.count - 1)
		}
	}
}
