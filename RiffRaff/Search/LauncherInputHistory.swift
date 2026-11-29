import Foundation

/// Keeps explicitly submitted launcher input for the lifetime of the panel.
struct LauncherInputHistory {
	private(set) var entries: [String] = []
	private var index: Int?
	private var draft = ""

	var isBrowsing: Bool { index != nil }

	mutating func record(_ input: String, limit: Int) {
		endBrowsing()
		guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
		entries.removeAll { $0 == input }
		entries.insert(input, at: 0)
		applyLimit(limit)
	}

	mutating func applyLimit(_ limit: Int) {
		let limit = RiffRaffConfig.clampedInputHistoryLimit(limit)
		if entries.count > limit { entries.removeLast(entries.count - limit) }
		if let index, !entries.indices.contains(index) { endBrowsing() }
	}

	mutating func older(from input: String) -> String? {
		guard !entries.isEmpty else { return nil }
		if let index {
			self.index = min(index + 1, entries.count - 1)
		} else {
			draft = input
			index = 0
		}
		return index.map { entries[$0] }
	}

	mutating func newer() -> String? {
		guard let index else { return nil }
		if index > 0 {
			self.index = index - 1
			return entries[index - 1]
		}
		let original = draft
		endBrowsing()
		return original
	}

	mutating func inputChanged(to input: String) {
		if let index, entries[index] != input { endBrowsing() }
	}

	mutating func endBrowsing() {
		index = nil
		draft = ""
	}
}
