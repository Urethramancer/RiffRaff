import Foundation

extension Notification.Name {
	static let riffRaffClearInputHistory = Notification.Name("RiffRaffClearInputHistory")
}

/// Stores and recalls submitted launcher input across categories with per-category limits.
struct LauncherInputHistory {
	struct Entry: Codable, Equatable, Sendable {
		var input: String
		var category: InputHistoryCategory
	}

	private(set) var records: [Entry] = []
	private var index: Int?
	private var draft = ""
	private let fileURL: URL?
	private static let saveQueue = DispatchQueue(label: "net.grimdork.RiffRaff.input-history-save", qos: .utility)

	var entries: [String] { records.map(\.input) }
	var isBrowsing: Bool { index != nil }

	init(fileURL: URL? = nil) {
		self.fileURL = fileURL
		if let fileURL {
			load(from: fileURL)
		}
	}

	static func defaultHistoryURL() -> URL {
		ConfigStore.defaultAppSupportDirectory().appendingPathComponent("input-history.json")
	}

	mutating func record(_ input: String, limit: Int) {
		endBrowsing()
		guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
		records.removeAll { $0.input == input }
		records.insert(Entry(input: input, category: .searches), at: 0)
		applyLimit(limit)
		save()
	}

	mutating func record(_ input: String, category: InputHistoryCategory, config: RiffRaffConfig) {
		endBrowsing()
		guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
		guard config.inputHistoryLimit > 0 else { return }
		let rule = config.inputHistoryRule(for: category)
		guard rule.enabled, rule.limit > 0 else { return }
		records.removeAll { $0.input == input }
		records.insert(Entry(input: input, category: category), at: 0)
		applyConfig(config)
	}

	mutating func applyLimit(_ limit: Int) {
		let limit = RiffRaffConfig.clampedInputHistoryLimit(limit)
		if records.count > limit { records.removeLast(records.count - limit) }
		if let index, !records.indices.contains(index) { endBrowsing() }
	}

	mutating func applyConfig(_ config: RiffRaffConfig) {
		let overallLimit = RiffRaffConfig.clampedInputHistoryLimit(config.inputHistoryLimit)
		guard overallLimit > 0 else {
			if !records.isEmpty {
				records.removeAll()
				endBrowsing()
				save()
			}
			return
		}

		var counts: [InputHistoryCategory: Int] = [:]
		var filtered: [Entry] = []
		filtered.reserveCapacity(min(records.count, overallLimit))

		for entry in records {
			let rule = config.inputHistoryRule(for: entry.category)
			guard rule.enabled, rule.limit > 0 else { continue }
			let count = counts[entry.category, default: 0]
			guard count < rule.limit else { continue }
			counts[entry.category] = count + 1
			filtered.append(entry)
			if filtered.count >= overallLimit { break }
		}

		if filtered != records {
			records = filtered
			if let index, !records.indices.contains(index) { endBrowsing() }
		}
		save()
	}

	mutating func clear() {
		records.removeAll()
		endBrowsing()
		save()
	}

	mutating func older(from input: String) -> String? {
		guard !records.isEmpty else { return nil }
		if let index {
			self.index = min(index + 1, records.count - 1)
		} else {
			draft = input
			index = 0
		}
		return index.map { records[$0].input }
	}

	mutating func newer() -> String? {
		guard let index else { return nil }
		if index > 0 {
			self.index = index - 1
			return records[index - 1].input
		}
		let original = draft
		endBrowsing()
		return original
	}

	mutating func inputChanged(to input: String) {
		if let index, records[index].input != input { endBrowsing() }
	}

	mutating func endBrowsing() {
		index = nil
		draft = ""
	}

	private mutating func load(from url: URL) {
		guard FileManager.default.fileExists(atPath: url.path) else { return }
		do {
			let data = try Data(contentsOf: url)
			records = try JSONDecoder().decode([Entry].self, from: data)
		} catch {
			records = []
		}
	}

	private func save() {
		guard let fileURL else { return }
		let snapshot = records
		Self.saveQueue.async {
			do {
				let dir = fileURL.deletingLastPathComponent()
				try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
				let data = try JSONEncoder().encode(snapshot)
				try data.write(to: fileURL, options: .atomic)
			} catch {
				NSLog("RiffRaff: failed to save input history: %@", error.localizedDescription)
			}
		}
	}
}
