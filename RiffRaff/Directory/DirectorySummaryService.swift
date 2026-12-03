import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// High-level media/file categories used in directory composition summaries.
nonisolated enum MediaCategory: String, CaseIterable, Identifiable, Sendable {
	case codeAndText = "Code & Text"
	case images = "Images"
	case video = "Video"
	case audio = "Audio"
	case documents = "Documents"
	case archives = "Archives"
	case appsAndBinaries = "Apps & Binaries"
	case other = "Other"

	var id: String { rawValue }

	var color: Color {
		switch self {
		case .codeAndText: return .blue
		case .images: return .purple
		case .video: return .pink
		case .audio: return .orange
		case .documents: return .teal
		case .archives: return .yellow
		case .appsAndBinaries: return .indigo
		case .other: return .gray
		}
	}
}

/// Aggregated statistics for a single media category within a directory.
nonisolated struct MediaCategoryBreakdown: Identifiable, Equatable, Sendable {
	let category: MediaCategory
	let fileCount: Int
	let bytes: Int64
	let fraction: Double

	var id: MediaCategory { category }
}

/// Recursive size and media composition summary for a directory.
nonisolated struct DirectorySummary: Equatable, Sendable {
	let directoryURL: URL
	let totalBytes: Int64
	let fileCount: Int
	let subdirectoryCount: Int
	let breakdown: [MediaCategoryBreakdown]
	let isScanning: Bool
	let wasTruncated: Bool

	var formattedSize: String {
		ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
	}
}

/// Asynchronously scans directories to report total size and media composition.
@Observable
final class DirectorySummaryService {
	private struct CacheEntry {
		let modDate: Date?
		let summary: DirectorySummary
	}

	private(set) var currentSummary: DirectorySummary?
	private var scanTask: Task<Void, Never>?
	private var scanGeneration: UInt64 = 0
	private var cache: [String: CacheEntry] = [:]
	private var cacheOrder: [String] = []
	private let maxCacheEntries = 64

	func summarize(directoryURL: URL?) {
		scanTask?.cancel()
		scanGeneration &+= 1
		let generation = scanGeneration
		guard let directoryURL else {
			currentSummary = nil
			return
		}

		let path = directoryURL.standardizedFileURL.path
		let modDate = (try? directoryURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate

		if let cached = cache[path], cached.modDate == modDate {
			currentSummary = cached.summary
			return
		}

		currentSummary = DirectorySummary(
			directoryURL: directoryURL,
			totalBytes: 0,
			fileCount: 0,
			subdirectoryCount: 0,
			breakdown: [],
			isScanning: true,
			wasTruncated: false
		)

		scanTask = Task.detached(priority: .userInitiated) { [weak self] in
			let summary = Self.computeSummary(
				for: directoryURL,
				isCancelled: { Task.isCancelled },
				onProgress: { partial in
					Task { @MainActor [weak self] in
						guard let self, self.scanGeneration == generation,
							  self.currentSummary?.isScanning == true else { return }
						self.currentSummary = partial
					}
				}
			)

			guard !Task.isCancelled else { return }
			await MainActor.run { [weak self] in
				guard let self, self.scanGeneration == generation else { return }
				self.currentSummary = summary
				if !summary.wasTruncated {
					self.storeCache(summary, modDate: modDate, for: path)
				}
			}
		}
	}

	func clear() {
		scanTask?.cancel()
		scanGeneration &+= 1
		currentSummary = nil
	}

	/// Maps a file URL and optional `UTType` to a `MediaCategory`.
	nonisolated static func categorize(url: URL, contentType: UTType?) -> MediaCategory {
		let resolvedType = contentType ?? UTType(filenameExtension: url.pathExtension.lowercased())

		if let type = resolvedType {
			if type.conforms(to: .image) { return .images }
			if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
			if type.conforms(to: .audio) { return .audio }
			if type.conforms(to: .archive) || type.conforms(to: .diskImage) { return .archives }
			if type.conforms(to: .applicationBundle) || type.conforms(to: .executable) || type.conforms(to: .unixExecutable) {
				return .appsAndBinaries
			}
			if type.conforms(to: .pdf)
				|| type.conforms(to: .spreadsheet)
				|| type.conforms(to: .presentation)
				|| type.conforms(to: .rtf)
				|| type.conforms(to: .rtfd) {
				return .documents
			}
			if type.conforms(to: .sourceCode)
				|| type.conforms(to: .json)
				|| type.conforms(to: .xml)
				|| type.conforms(to: .yaml)
				|| type.conforms(to: .shellScript)
				|| type.conforms(to: .plainText) {
				return .codeAndText
			}
		}

		switch url.pathExtension.lowercased() {
		case "swift", "go", "rs", "c", "cc", "cpp", "h", "hpp", "m", "mm", "py", "js", "ts", "tsx", "jsx",
			 "json", "yaml", "yml", "toml", "xml", "html", "css", "sh", "zsh", "bash", "sql", "meh", "fiat":
			return .codeAndText
		case "md", "markdown", "txt", "pdf", "doc", "docx", "pages", "numbers", "key", "csv", "xls", "xlsx", "ppt", "pptx":
			return .documents
		case "png", "jpg", "jpeg", "gif", "webp", "heic", "svg", "tiff", "bmp", "ico", "raw":
			return .images
		case "mp4", "mov", "mkv", "avi", "webm", "m4v":
			return .video
		case "mp3", "wav", "flac", "aac", "m4a", "ogg", "aiff":
			return .audio
		case "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "dmg", "pkg":
			return .archives
		case "app", "dylib", "so", "a", "o":
			return .appsAndBinaries
		default:
			return .other
		}
	}

	/// Synchronously walks `directoryURL` up to `maxEntries` items; safe to run off the main actor.
	nonisolated static func computeSummary(
		for directoryURL: URL,
		maxEntries: Int = 40_000,
		isCancelled: () -> Bool = { false },
		onProgress: ((DirectorySummary) -> Void)? = nil
	) -> DirectorySummary {
		let fm = FileManager.default
		let keys: [URLResourceKey] = [
			.isRegularFileKey,
			.isDirectoryKey,
			.isPackageKey,
			.fileSizeKey,
			.totalFileAllocatedSizeKey,
			.contentTypeKey
		]

		guard let enumerator = fm.enumerator(
			at: directoryURL,
			includingPropertiesForKeys: keys,
			options: [.skipsPackageDescendants]
		) else {
			return DirectorySummary(
				directoryURL: directoryURL,
				totalBytes: 0,
				fileCount: 0,
				subdirectoryCount: 0,
				breakdown: [],
				isScanning: false,
				wasTruncated: false
			)
		}

		var totalBytes: Int64 = 0
		var fileCount = 0
		var subdirCount = 0
		var categoryBytes: [MediaCategory: Int64] = [:]
		var categoryCounts: [MediaCategory: Int] = [:]
		var seenEntries = 0
		var wasTruncated = false
		var lastProgressTime = Date()

		for case let itemURL as URL in enumerator {
			if isCancelled() { break }
			seenEntries += 1
			if seenEntries > maxEntries {
				wasTruncated = true
				break
			}

			guard let values = try? itemURL.resourceValues(forKeys: Set(keys)) else { continue }
			let isPackage = values.isPackage ?? false
			let isDirectory = (values.isDirectory ?? false) && !isPackage

			if isDirectory {
				subdirCount += 1
				continue
			}

			if (values.isRegularFile ?? false) || isPackage {
				let size = Int64(values.fileSize ?? values.totalFileAllocatedSize ?? 0)
				let category = categorize(url: itemURL, contentType: values.contentType)
				totalBytes += size
				fileCount += 1
				categoryBytes[category, default: 0] += size
				categoryCounts[category, default: 0] += 1
			}

			if let onProgress, seenEntries % 600 == 0, Date().timeIntervalSince(lastProgressTime) >= 0.12 {
				lastProgressTime = Date()
				onProgress(
					buildSummary(
						directoryURL: directoryURL,
						totalBytes: totalBytes,
						fileCount: fileCount,
						subdirCount: subdirCount,
						categoryBytes: categoryBytes,
						categoryCounts: categoryCounts,
						isScanning: true,
						wasTruncated: false
					)
				)
			}
		}

		return buildSummary(
			directoryURL: directoryURL,
			totalBytes: totalBytes,
			fileCount: fileCount,
			subdirCount: subdirCount,
			categoryBytes: categoryBytes,
			categoryCounts: categoryCounts,
			isScanning: false,
			wasTruncated: wasTruncated
		)
	}

	nonisolated private static func buildSummary(
		directoryURL: URL,
		totalBytes: Int64,
		fileCount: Int,
		subdirCount: Int,
		categoryBytes: [MediaCategory: Int64],
		categoryCounts: [MediaCategory: Int],
		isScanning: Bool,
		wasTruncated: Bool
	) -> DirectorySummary {
		let denominator = max(Double(totalBytes), 1.0)
		let breakdown: [MediaCategoryBreakdown] = categoryCounts.keys.map { category in
			let bytes = categoryBytes[category, default: 0]
			let count = categoryCounts[category, default: 0]
			let fraction = totalBytes > 0 ? Double(bytes) / denominator : Double(count) / max(Double(fileCount), 1.0)
			return MediaCategoryBreakdown(
				category: category,
				fileCount: count,
				bytes: bytes,
				fraction: fraction
			)
		}
		.sorted {
			if $0.bytes != $1.bytes { return $0.bytes > $1.bytes }
			return $0.fileCount > $1.fileCount
		}

		return DirectorySummary(
			directoryURL: directoryURL,
			totalBytes: totalBytes,
			fileCount: fileCount,
			subdirectoryCount: subdirCount,
			breakdown: breakdown,
			isScanning: isScanning,
			wasTruncated: wasTruncated
		)
	}

	private func storeCache(_ summary: DirectorySummary, modDate: Date?, for path: String) {
		if cache[path] == nil {
			cacheOrder.append(path)
			if cacheOrder.count > maxCacheEntries, let oldest = cacheOrder.first {
				cacheOrder.removeFirst()
				cache.removeValue(forKey: oldest)
			}
		}
		cache[path] = CacheEntry(modDate: modDate, summary: summary)
	}
}
