import Foundation

nonisolated struct HTTPPreview: Sendable {
	let status: Int
	let elapsed: Double
	let data: Data
	let truncated: Bool
	let headers: String
	let mimeType: String?
	let expectedLength: Int64

	var body: String {
		if data.isEmpty { return "No response body." }
		let mime = mimeType ?? ""
		let textType = mime.hasPrefix("text/") || mime.contains("json") || mime.contains("xml")
			|| mime == "application/javascript" || mime == "application/x-www-form-urlencoded"
		let truncation = truncated ? "\n\nPreview limit reached." : ""
		if textType || (mime.isEmpty && !data.contains(0) && String(data: data, encoding: .utf8) != nil) {
			return String(decoding: data, as: UTF8.self) + truncation
		}
		let size = expectedLength >= 0 ? "\(expectedLength) bytes reported" : "\(data.count) bytes read"
		return "Binary response\n\(mimeType ?? "Unknown content type")\n\(size)" + truncation
	}

	private final class FirstResponse: NSObject, URLSessionTaskDelegate {
		func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
			newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
			completionHandler(nil)
		}
	}

	@concurrent static func fetch(method: String, url: URL, byteLimit: Int = 1024 * 1024) async throws -> Self {
		guard method == "GET" || method == "HEAD", url.user == nil, url.password == nil else {
			throw NetworkDiagnostics.Failure.message("Use GET or HEAD with a URL that has no user credentials.")
		}
		switch url.scheme?.lowercased() {
		case "http": return try await fetchPlainHTTP(method: method, url: url, byteLimit: byteLimit)
		case "https": return try await fetchHTTPS(method: method, url: url, byteLimit: byteLimit)
		default: throw NetworkDiagnostics.Failure.message("Use an HTTP or HTTPS URL.")
		}
	}

	@concurrent private static func fetchHTTPS(method: String, url: URL, byteLimit: Int) async throws -> Self {
		let configuration = URLSessionConfiguration.ephemeral
		configuration.timeoutIntervalForRequest = 10
		configuration.timeoutIntervalForResource = 10
		configuration.httpShouldSetCookies = false
		configuration.httpCookieStorage = nil
		configuration.urlCredentialStorage = nil
		configuration.urlCache = nil
		let session = URLSession(configuration: configuration, delegate: FirstResponse(), delegateQueue: nil)
		defer { session.invalidateAndCancel() }
		var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
		request.httpMethod = method
		let started = DispatchTime.now().uptimeNanoseconds
		let (bytes, response) = try await session.bytes(for: request)
		guard let http = response as? HTTPURLResponse else {
			throw NetworkDiagnostics.Failure.message("The server returned an invalid HTTP response.")
		}
		var data = Data()
		var truncated = false
		for try await byte in bytes {
			if data.count == byteLimit { truncated = true; break }
			data.append(byte)
		}
		let fields = http.allHeaderFields.map { "\($0.key): \($0.value)" }.sorted()
		let headers = String(fields.joined(separator: "\n").prefix(64 * 1024))
		return Self(status: http.statusCode, elapsed: Double(DispatchTime.now().uptimeNanoseconds - started) / 1e9,
			data: data, truncated: truncated, headers: headers, mimeType: http.mimeType, expectedLength: http.expectedContentLength)
	}

	@concurrent private static func fetchPlainHTTP(method: String, url: URL, byteLimit: Int) async throws -> Self {
		// A single HTTP-only transfer leaves the app-wide transport security policy in place.
		let target = url.absoluteString
		guard target.utf8.count <= 8 * 1024, !target.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
			throw NetworkDiagnostics.Failure.message("The HTTP URL is too long or contains a control character.")
		}
		let escaped = target.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
		let input = Data("url = \"\(escaped)\"\n".utf8)
		let headerLimit = 64 * 1024
		let started = DispatchTime.now().uptimeNanoseconds
		var arguments = ["--disable", "--silent", "--globoff", "--no-buffer", "--noproxy", "*", "--proto", "=http",
			"--max-time", "10", "--include", "--config", "-"]
		if method == "HEAD" { arguments.append("--head") }
		let response = try await BoundedCommand.run("/usr/bin/curl", arguments: arguments, timeout: .seconds(10),
			byteLimit: headerLimit + byteLimit + 1, environment: ["LC_ALL": "C"], input: input, stopAtLimit: true)
		if response.timedOut || response.status == 28 {
			throw NetworkDiagnostics.Failure.message("The HTTP request timed out.")
		}
		guard response.status == 0 else {
			throw NetworkDiagnostics.Failure.message("The HTTP request failed (curl status \(response.status)).")
		}

		let delimiter = Data([13, 10, 13, 10])
		var start = response.data.startIndex
		while let boundary = response.data[start...].range(of: delimiter), boundary.upperBound <= headerLimit {
			let lines = String(decoding: response.data[start..<boundary.lowerBound], as: UTF8.self)
				.components(separatedBy: "\r\n")
			guard let status = lines.first?.split(separator: " ", maxSplits: 2).dropFirst().first.flatMap({ Int($0) }) else { break }
			start = boundary.upperBound
			if (100..<200).contains(status) && status != 101 { continue }
			let fields = lines.dropFirst()
			func header(_ name: String) -> String? {
				fields.first { $0.lowercased().hasPrefix(name + ":") }?
					.split(separator: ":", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) }
			}
			let body = method == "HEAD" ? response.data.suffix(0) : response.data[start...]
			let mime = header("content-type")?.split(separator: ";", maxSplits: 1).first.map { $0.lowercased() }
			let elapsed = Double(DispatchTime.now().uptimeNanoseconds - started) / 1e9
			return Self(status: status, elapsed: elapsed, data: Data(body.prefix(byteLimit)),
				truncated: response.truncated || body.count > byteLimit, headers: fields.joined(separator: "\n"),
				mimeType: mime, expectedLength: header("content-length").flatMap(Int64.init) ?? -1)
		}
		throw NetworkDiagnostics.Failure.message("The HTTP response headers are invalid or exceed the preview limit.")
	}
}
