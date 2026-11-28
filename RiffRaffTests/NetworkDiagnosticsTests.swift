import Foundation
import Network
import Security
import XCTest
@testable import RiffRaff

@MainActor
final class NetworkDiagnosticsTests: XCTestCase {
	func testNetworkCommandsExposeExplicitActionsAndRejectUnsupportedInput() {
		func kinds(_ command: String, _ argument: String) -> [LauncherItemKind] {
			NetworkToolQuery.items(command: command, argument: argument, ports: nil)?.map(\.kind) ?? []
		}
		XCTAssertEqual(kinds("ip", ""), [.utility(.network(.localIP)), .utility(.network(.publicIP))])
		XCTAssertEqual(kinds("dig", "fixture.example").first, .utility(.network(.dig("fixture.example", .A))))
		XCTAssertEqual(kinds("dig", "fixture.example").count, DNSRecordType.allCases.count)
		XCTAssertEqual(kinds("whois", "fixture.example"), [.utility(.informational)])
		XCTAssertEqual(kinds("http", "POST https://fixture.example"), [.utility(.informational)])
		XCTAssertEqual(kinds("http", "file:///sample"), [.utility(.informational)])
		XCTAssertEqual(kinds("cert", "[::1]:7443"), [.utility(.network(.certificate("::1", 7443)))])
		XCTAssertEqual(kinds("cert", "fixture.example:0"), [.utility(.informational)])
	}

	func testDNSRecordFixtures() {
		let target: [UInt8] = [4, 109, 97, 105, 108, 4, 116, 101, 115, 116, 0]
		XCTAssertEqual(DNSDiagnostics.recordValue(type: .A, data: [192, 0, 2, 1]), "192.0.2.1")
		XCTAssertEqual(DNSDiagnostics.recordValue(type: .AAAA, data: Array(repeating: 0, count: 15) + [1]), "::1")
		XCTAssertEqual(DNSDiagnostics.recordValue(type: .MX, data: [0, 10] + target), "10 mail.test.")
		XCTAssertEqual(DNSDiagnostics.recordValue(type: .SRV, data: [0, 1, 0, 2, 0, 25] + target), "1 2 25 mail.test.")
		XCTAssertEqual(DNSDiagnostics.recordValue(type: .PTR, data: target), "mail.test.")
		XCTAssertEqual(DNSDiagnostics.recordValue(type: .TXT, data: [3, 97, 98, 99]), "\"abc\"")
		XCTAssertNil(DNSDiagnostics.recordValue(type: .MX, data: [0, 10, 4, 109]))
		XCTAssertEqual(DNSDiagnostics.reverseName("192.0.2.1"), "1.2.0.192.in-addr.arpa.")
		XCTAssertTrue(DNSDiagnostics.reverseName("::1")?.hasPrefix("1.0.0.") == true)
	}

	func testSystemResolverReturnsBothLoopbackAddressFamilies() async throws {
		let resolved = try await DNSDiagnostics.resolve("localhost")
		let addresses = Set(resolved.split(whereSeparator: \.isNewline).map(String.init))
		XCTAssertTrue(addresses.contains("127.0.0.1"))
		XCTAssertTrue(addresses.contains("::1"))
	}

	func testPortAndWhoisFixtures() {
		let output = """
		p100
		cFixture
		f1
		tIPv4
		PTCP
		n*:1234
		TST=LISTEN
		f2
		tIPv6
		PUDP
		n[::1]:5000->[::1]:5001
		f3
		tIPv4
		PTCP
		n*:5555
		TST=ESTABLISHED
		f4
		tIPv4
		PUDP
		n*:*
		"""
		let ports = NetworkDiagnostics.parsePorts(output)
		XCTAssertEqual(ports.map(\.port), [1234, 5000])
		XCTAssertEqual(ports.map(\.address), ["*", "::1"])
		XCTAssertEqual(ports.map(\.process), ["Fixture", "Fixture"])
		XCTAssertEqual(ports.map(\.pid), [100, 100])

		let whois = BoundedCommand.Output(data: Data("NetRange: 192.0.2.0 – 192.0.2.255\n".utf8), status: -1, truncated: true, timedOut: true)
		let preview = NetworkDiagnostics.formatWHOIS(whois)
		XCTAssertTrue(preview.contains("NetRange:"))
		XCTAssertTrue(preview.contains("timed out"))
		XCTAssertTrue(preview.contains("Output limit"))
	}

	func testHTTPPreviewStopsAtFirstResponseAndSeparatesHeaders() async throws {
		let response = "HTTP/1.1 302 Found\r\nLocation: /other\r\nContent-Type: text/plain\r\nContent-Length: 8\r\nConnection: close\r\n\r\nredirect"
		let listener = try await serve(Data(response.utf8))
		defer { listener.cancel() }
		let port = try XCTUnwrap(listener.port?.rawValue)
		let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/"))
		let preview = try await HTTPPreview.fetch(method: "GET", url: url, byteLimit: 4)
		XCTAssertEqual(preview.status, 302)
		XCTAssertEqual(preview.data, Data("redi".utf8))
		XCTAssertTrue(preview.truncated)
		XCTAssertTrue(preview.body.contains("Preview limit reached."))
		XCTAssertTrue(preview.headers.localizedCaseInsensitiveContains("Location: /other"))
	}

	func testHTTPPreviewUsesMetadataForBinaryBody() async throws {
		let response = Data("HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: 3\r\nConnection: close\r\n\r\n".utf8) + Data([0, 1, 255])
		let listener = try await serve(response)
		defer { listener.cancel() }
		let port = try XCTUnwrap(listener.port?.rawValue)
		let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/"))
		let preview = try await HTTPPreview.fetch(method: "GET", url: url)
		XCTAssertEqual(preview.status, 200)
		XCTAssertEqual(preview.body, "Binary response\napplication/octet-stream\n3 bytes reported")
	}

	func testHTTPHeadReturnsHeadersWithoutWaitingForTheBody() async throws {
		let response = "HTTP/1.1 200 OK\r\nContent-Length: 5000\r\nConnection: close\r\n\r\n"
		let listener = try await serve(Data(response.utf8))
		defer { listener.cancel() }
		let port = try XCTUnwrap(listener.port?.rawValue)
		let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/"))
		let preview = try await HTTPPreview.fetch(method: "HEAD", url: url)
		XCTAssertEqual(preview.body, "No response body.")
		XCTAssertTrue(preview.headers.localizedCaseInsensitiveContains("Content-Length: 5000"))
	}

	func testTLSInspectorReportsCertificateAndRejectsUntrustedPeer() async throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
			attributes: [.posixPermissions: 0o700])
		defer { try? FileManager.default.removeItem(at: directory) }
		let generated = try await BoundedCommand.run("/usr/bin/openssl",
			arguments: ["req", "-x509", "-newkey", "rsa:2048", "-sha256", "-days", "1", "-nodes",
						"-subj", "/CN=Riff-Raff Loopback Fixture", "-keyout", "fixture-private.pem", "-out", "fixture-cert.pem"],
			directory: directory)
		XCTAssertEqual(generated.status, 0)
		let packed = try await BoundedCommand.run("/usr/bin/openssl",
			arguments: ["pkcs12", "-export", "-out", "fixture.p12", "-inkey", "fixture-private.pem",
						"-in", "fixture-cert.pem", "-passout", "pass:fixture-only"], directory: directory)
		XCTAssertEqual(packed.status, 0)
		let credentials = try Data(contentsOf: directory.appendingPathComponent("fixture.p12"))
		var imported: CFArray?
		let options = [kSecImportExportPassphrase as String: "fixture-only", kSecImportToMemoryOnly as String: true] as [String: Any]
		let status = SecPKCS12Import(credentials as CFData, options as CFDictionary, &imported)
		XCTAssertEqual(status, errSecSuccess)
		let item = try XCTUnwrap((imported as? [[String: Any]])?.first?[kSecImportItemIdentity as String])
		guard CFGetTypeID(item as CFTypeRef) == SecIdentityGetTypeID() else { return XCTFail("Expected a fixture identity") }
		let identity = item as! SecIdentity
		let tls = NWProtocolTLS.Options()
		let wrapped = try XCTUnwrap(sec_identity_create(identity))
		sec_protocol_options_set_local_identity(tls.securityProtocolOptions, wrapped)
		let listener = try await serve(Data(), tls: tls)
		defer { listener.cancel() }
		let port = try XCTUnwrap(listener.port?.rawValue)
		let preview = try await CertificateInspector.inspect("127.0.0.1", port: port)
		XCTAssertTrue(preview.contains("Trust failed"))
		XCTAssertTrue(preview.contains("Riff-Raff Loopback Fixture"))
		XCTAssertTrue(preview.contains("SHA-256:"))
		XCTAssertFalse(preview.contains("Expiry: Unavailable"))
	}

	private func serve(_ response: Data, tls: NWProtocolTLS.Options? = nil) async throws -> NWListener {
		let parameters = NWParameters(tls: tls, tcp: .init())
		parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
		let listener = try NWListener(using: parameters)
		let queue = DispatchQueue(label: "net.grimdork.RiffRaff.loopback-test")
		let ready = expectation(description: "Loopback listener ready")
		listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
		listener.newConnectionHandler = { connection in
			connection.start(queue: queue)
			connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { _, _, _, error in
				guard error == nil else { connection.cancel(); return }
				connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
			}
		}
		listener.start(queue: queue)
		await fulfillment(of: [ready], timeout: 3)
		return listener
	}
}
