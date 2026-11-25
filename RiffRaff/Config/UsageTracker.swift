import Foundation

/// Persists frequency and recency data to prioritise often-used launch targets.
final class UsageTracker {
	struct Record: Codable, Equatable {
		var count: Int
		var lastUsed: Date
	}

	private var records: [String: Record] = [:]
	private let historyFileURL: URL
	private let saveQueue = DispatchQueue(label: "net.grimdork.RiffRaff.usage-save", qos: .utility)
	private var pendingSaveWorkItem: DispatchWorkItem?

	init(historyFileURL: URL? = nil) {
		self.historyFileURL = historyFileURL ?? ConfigStore.defaultAppSupportDirectory().appendingPathComponent("history.json")
		load()
	}

	func recordUse(for key: String, at date: Date = Date()) {
		var current = records[key] ?? Record(count: 0, lastUsed: date)
		current.count += 1
		current.lastUsed = date
		records[key] = current
		save()
	}

	/// Returns a positive ranking bonus based on launch frequency and recency.
	func scoreBonus(for key: String, now: Date = Date()) -> Double {
		guard let record = records[key] else { return 0 }
		let frequencyScore = log2(Double(record.count) + 1.0) * 18.0
		let hoursSinceUse = max(0, now.timeIntervalSince(record.lastUsed) / 3600.0)
		let recencyScore = 25.0 / (1.0 + hoursSinceUse / 24.0)
		return frequencyScore + recencyScore
	}

	private func load() {
		guard FileManager.default.fileExists(atPath: historyFileURL.path) else { return }
		do {
			let data = try Data(contentsOf: historyFileURL)
			records = try JSONDecoder().decode([String: Record].self, from: data)
		} catch {
			records = [:]
		}
	}

	private func save() {
		pendingSaveWorkItem?.cancel()
		let snapshot = records
		let targetURL = historyFileURL
		let workItem = DispatchWorkItem {
			do {
				let dir = targetURL.deletingLastPathComponent()
				try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
				let data = try JSONEncoder().encode(snapshot)
				try data.write(to: targetURL, options: .atomic)
			} catch {
				NSLog("RiffRaff: failed to save usage history: %@", error.localizedDescription)
			}
		}
		pendingSaveWorkItem = workItem
		saveQueue.asyncAfter(deadline: .now() + 0.3, execute: workItem)
	}
}
