import AppKit
import Foundation

/// Fetches, caches, and periodically retries website favicons for URL keyword shortcuts.
final class SiteFaviconService {
	private let cacheDirectory: URL
	private let metadataURL: URL
	private let retryInterval: TimeInterval
	private let allowNetwork: Bool
	private var memoryCache: [String: NSImage] = [:]
	private var failedAttempts: [String: Date] = [:]
	private var inFlightHosts: Set<String> = []
	private var trackedOrigins: [String: URL] = [:]
	private var retryTask: Task<Void, Never>?
	private let session: URLSession

	var onIconUpdated: (() -> Void)?

	init(
		cacheDirectory: URL? = nil,
		retryInterval: TimeInterval = 6 * 60 * 60,
		allowNetwork: Bool = true
	) {
		let dir = cacheDirectory ?? ConfigStore.defaultAppSupportDirectory().appendingPathComponent("favicons", isDirectory: true)
		self.cacheDirectory = dir
		self.metadataURL = dir.appendingPathComponent("retry-state.json")
		self.retryInterval = retryInterval
		self.allowNetwork = allowNetwork

		let config = URLSessionConfiguration.ephemeral
		config.httpShouldSetCookies = false
		config.urlCredentialStorage = nil
		config.urlCache = nil
		config.timeoutIntervalForRequest = 6
		config.timeoutIntervalForResource = 10
		config.httpAdditionalHeaders = ["User-Agent": "Riff-Raff"]
		self.session = URLSession(configuration: config)

		loadFailureMetadata()
	}

	deinit {
		retryTask?.cancel()
		session.invalidateAndCancel()
	}

	/// Extracts the HTTP(S) origin (scheme + host + optional port) for a URL keyword rule.
	static func originURL(for rule: KeywordRule) -> URL? {
		guard rule.actionKind == .urlTemplate else { return nil }
		let candidate = rule.searchURL(for: "example") ?? URL(string: rule.expandedTarget(rawQuery: "example"))
		guard let url = candidate, let scheme = url.scheme?.lowercased(),
			  scheme == "http" || scheme == "https",
			  let host = url.host?.lowercased(), !host.isEmpty else {
			return nil
		}
		var components = URLComponents()
		components.scheme = scheme
		components.host = host
		components.port = url.port
		return components.url
	}

	/// Returns a stable cache key for an origin URL (including non-default port if present).
	private static func cacheKey(for origin: URL) -> String? {
		guard let host = origin.host?.lowercased(), !host.isEmpty else { return nil }
		if let port = origin.port {
			return "\(host)_\(port)"
		}
		return host
	}

	/// Returns a cached favicon if available; otherwise triggers a background fetch and returns `nil`.
	func cachedIcon(for rule: KeywordRule) -> NSImage? {
		guard let origin = Self.originURL(for: rule), let key = Self.cacheKey(for: origin) else { return nil }
		return cachedIcon(forOrigin: origin, key: key)
	}

	/// Pre-fetches favicons for all configured URL keyword rules and schedules periodic retries for missing ones.
	func sync(rules: [KeywordRule]) {
		var origins: [String: URL] = [:]
		for rule in rules {
			if let origin = Self.originURL(for: rule), let key = Self.cacheKey(for: origin) {
				origins[key] = origin
			}
		}
		trackedOrigins = origins
		for (key, origin) in origins {
			_ = cachedIcon(forOrigin: origin, key: key)
		}
		schedulePeriodicRetry()
	}

	private func cachedIcon(forOrigin origin: URL, key: String) -> NSImage? {
		if let cached = memoryCache[key] {
			return cached
		}

		let fileURL = iconFileURL(forKey: key)
		if let data = try? Data(contentsOf: fileURL), let image = Self.decodedIcon(from: data) {
			memoryCache[key] = image
			return image
		}

		trackedOrigins[key] = origin
		triggerFetchIfEligible(key: key, origin: origin)
		return nil
	}

	private func triggerFetchIfEligible(key: String, origin: URL, force: Bool = false) {
		guard allowNetwork, !inFlightHosts.contains(key), memoryCache[key] == nil else { return }
		if !force, let lastFailed = failedAttempts[key], Date().timeIntervalSince(lastFailed) < retryInterval {
			return
		}

		inFlightHosts.insert(key)
		let session = self.session
		Task { [weak self] in
			let pngData = await Self.fetchFaviconPNG(for: origin, session: session)
			guard let self else { return }
			self.inFlightHosts.remove(key)
			if let pngData, let image = Self.decodedIcon(from: pngData) {
				self.memoryCache[key] = image
				self.failedAttempts.removeValue(forKey: key)
				self.saveIconData(pngData, forKey: key)
				self.saveFailureMetadata()
				self.onIconUpdated?()
			} else {
				self.failedAttempts[key] = Date()
				self.saveFailureMetadata()
			}
		}
	}

	private func schedulePeriodicRetry() {
		guard allowNetwork else { return }
		retryTask?.cancel()
		guard !trackedOrigins.isEmpty else { return }
		let interval = max(60, retryInterval)
		retryTask = Task { [weak self] in
			while !Task.isCancelled {
				try? await Task.sleep(for: .seconds(interval))
				guard !Task.isCancelled, let self else { return }
				for (key, origin) in self.trackedOrigins where self.memoryCache[key] == nil {
					self.triggerFetchIfEligible(key: key, origin: origin)
				}
			}
		}
	}

	private func iconFileURL(forKey key: String) -> URL {
		let safe = key.map { ($0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_")) ? $0 : "_" }
		return cacheDirectory.appendingPathComponent("\(String(safe)).png")
	}

	private func saveIconData(_ data: Data, forKey key: String) {
		do {
			try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
			try data.write(to: iconFileURL(forKey: key), options: .atomic)
		} catch {
			// Best-effort cache write; keep in-memory copy.
		}
	}

	private func loadFailureMetadata() {
		guard let data = try? Data(contentsOf: metadataURL),
			  let decoded = try? JSONDecoder().decode([String: Date].self, from: data) else {
			return
		}
		failedAttempts = decoded
	}

	private func saveFailureMetadata() {
		do {
			try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
			let data = try JSONEncoder().encode(failedAttempts)
			try data.write(to: metadataURL, options: .atomic)
		} catch {
			// Best-effort metadata persistence.
		}
	}

	nonisolated private static func fetchFaviconPNG(for origin: URL, session: URLSession) async -> Data? {
		// 1. Try standard /favicon.ico first
		if let icoURL = URL(string: "/favicon.ico", relativeTo: origin)?.absoluteURL,
		   let data = await downloadData(from: icoURL, maxBytes: 512 * 1024, session: session),
		   let png = normalizedPNGData(from: data) {
			return png
		}

		// 2. Fallback: inspect homepage HTML <link rel="...icon..."> tags (bounded to 6 candidates)
		if let htmlData = await downloadData(from: origin, maxBytes: 256 * 1024, session: session) {
			let html = String(decoding: htmlData, as: UTF8.self)
			for href in extractIconHrefs(from: html).prefix(6) {
				guard let iconURL = URL(string: href, relativeTo: origin)?.absoluteURL,
					  let scheme = iconURL.scheme?.lowercased(),
					  scheme == "http" || scheme == "https" else {
					continue
				}
				if let data = await downloadData(from: iconURL, maxBytes: 512 * 1024, session: session),
				   let png = normalizedPNGData(from: data) {
					return png
				}
			}
		}

		return nil
	}

	nonisolated private static func downloadData(from url: URL, maxBytes: Int, session: URLSession) async -> Data? {
		var request = URLRequest(url: url)
		request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
		do {
			let (bytes, response) = try await session.bytes(for: request)
			guard let http = response as? HTTPURLResponse,
				  (200..<300).contains(http.statusCode) else {
				return nil
			}
			if http.expectedContentLength > Int64(maxBytes) {
				return nil
			}
			var data = Data()
			data.reserveCapacity(min(maxBytes, 16 * 1024))
			for try await byte in bytes {
				if data.count >= maxBytes { return nil }
				data.append(byte)
			}
			return data.isEmpty ? nil : data
		} catch {
			return nil
		}
	}

	/// Extracts candidate icon URLs from HTML `<link>` tags, preferring standard icons over touch icons.
	nonisolated static func extractIconHrefs(from html: String) -> [String] {
		let pattern = #"<link\b[^>]*>"#
		guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
			return []
		}
		let range = NSRange(html.startIndex..<html.endIndex, in: html)
		var standard: [String] = []
		var touch: [String] = []

		for match in regex.matches(in: html, range: range) {
			guard let tagRange = Range(match.range, in: html) else { continue }
			let tag = String(html[tagRange])
			guard let rel = attributeValue(named: "rel", in: tag)?.lowercased(),
				  let href = attributeValue(named: "href", in: tag),
				  !href.isEmpty else {
				continue
			}
			let tokens = Set(rel.split(whereSeparator: \.isWhitespace).map(String.init))
			if tokens.contains("icon") {
				standard.append(href)
			} else if tokens.contains("apple-touch-icon") || tokens.contains("apple-touch-icon-precomposed") {
				touch.append(href)
			}
		}
		return standard + touch
	}

	nonisolated private static func attributeValue(named name: String, in tag: String) -> String? {
		let pattern = #"\b"# + name + #"\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#
		guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
			return nil
		}
		let range = NSRange(tag.startIndex..<tag.endIndex, in: tag)
		guard let match = regex.firstMatch(in: tag, range: range) else { return nil }
		for group in 1...3 {
			let r = match.range(at: group)
			if r.location != NSNotFound, let swiftRange = Range(r, in: tag) {
				return String(tag[swiftRange]).trimmingCharacters(in: .whitespacesAndNewlines)
			}
		}
		return nil
	}

	nonisolated private static func normalizedPNGData(from data: Data) -> Data? {
		guard let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 else {
			return nil
		}
		let targetPixels = 64
		guard let rep = NSBitmapImageRep(
			bitmapDataPlanes: nil,
			pixelsWide: targetPixels,
			pixelsHigh: targetPixels,
			bitsPerSample: 8,
			samplesPerPixel: 4,
			hasAlpha: true,
			isPlanar: false,
			colorSpaceName: .deviceRGB,
			bytesPerRow: 0,
			bitsPerPixel: 0
		) else {
			return nil
		}
		rep.size = NSSize(width: 32, height: 32)
		NSGraphicsContext.saveGraphicsState()
		if let context = NSGraphicsContext(bitmapImageRep: rep) {
			NSGraphicsContext.current = context
			context.imageInterpolation = .high
			image.draw(in: NSRect(x: 0, y: 0, width: 32, height: 32), from: .zero, operation: .sourceOver, fraction: 1.0)
		}
		NSGraphicsContext.restoreGraphicsState()
		return rep.representation(using: .png, properties: [:])
	}

	private static func decodedIcon(from data: Data) -> NSImage? {
		guard let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 else {
			return nil
		}
		image.size = NSSize(width: 32, height: 32)
		return image
	}
}
