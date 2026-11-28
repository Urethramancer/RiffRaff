import CryptoKit
import Foundation
import Network
import Security

nonisolated enum CertificateInspector {
	@concurrent static func inspect(_ host: String, port: UInt16) async throws -> String {
		guard let endpointPort = NWEndpoint.Port(rawValue: port) else {
			throw NetworkDiagnostics.Failure.message("Invalid TLS port.")
		}
		let (updates, continuation) = AsyncStream.makeStream(of: Result<String, NetworkDiagnostics.Failure>.self)
		let options = NWProtocolTLS.Options()
		let queue = DispatchQueue(label: "net.grimdork.RiffRaff.certificate", qos: .userInitiated)
		if NetworkDiagnostics.ipFamily(host) == nil {
			sec_protocol_options_set_tls_server_name(options.securityProtocolOptions, host)
		}
		sec_protocol_options_set_verify_block(options.securityProtocolOptions, { metadata, wrappedTrust, complete in
			let trust = sec_trust_copy_ref(wrappedTrust).takeRetainedValue()
			var existingPolicies: CFArray?
			let copyStatus = SecTrustCopyPolicies(trust, &existingPolicies)
			let policies = (existingPolicies as? [SecPolicy] ?? []) + [SecPolicyCreateSSL(true, host as CFString)]
			let policyStatus = copyStatus == errSecSuccess ? SecTrustSetPolicies(trust, policies as CFArray) : copyStatus
			var error: CFError?
			let trusted = policyStatus == errSecSuccess && SecTrustEvaluateWithError(trust, &error)
			var chain: [SecCertificate] = []
			sec_protocol_metadata_access_peer_certificate_chain(metadata) { wrapped in
				if chain.count < 20 { chain.append(sec_certificate_copy_ref(wrapped).takeRetainedValue()) }
			}
			complete(trusted)
			let verdict = trusted ? "Trusted by macOS" : "Trust failed: \(error.map { CFErrorCopyDescription($0) as String } ?? "macOS could not evaluate the certificate")"
			let items = chain.enumerated().map { certificateDetails($0.element, index: $0.offset + 1) }
			let report = ([verdict] + (items.isEmpty ? ["The peer certificate chain is unavailable."] : items))
				.joined(separator: "\n\n")
			continuation.yield(.success(report))
		}, queue)

		let connection = NWConnection(host: NWEndpoint.Host(host), port: endpointPort, using: NWParameters(tls: options, tcp: .init()))
		connection.stateUpdateHandler = { state in
			switch state {
			case .failed(let error):
				continuation.yield(.failure(.message(error.localizedDescription)))
			default: break
			}
		}
		let timeout = Task {
			try await Task.sleep(for: .seconds(10))
			continuation.yield(.failure(.message("TLS connection timed out.")))
		}
		defer {
			timeout.cancel()
			continuation.finish()
			connection.cancel()
		}
		connection.start(queue: queue)
		for await result in updates { return try result.get() }
		throw CancellationError()
	}

	private static func certificateDetails(_ certificate: SecCertificate, index: Int) -> String {
		let keys = [kSecOIDX509V1IssuerName, kSecOIDSubjectAltName] as CFArray
		let values = SecCertificateCopyValues(certificate, keys, nil) as? [String: Any]
		func display(_ oid: CFString) -> String? {
			guard let property = values?[oid as String] as? [String: Any] else { return nil }
			let fields = propertyValues(property[kSecPropertyKeyValue as String])
			return fields.isEmpty ? nil : fields.joined(separator: ", ")
		}
		let name = SecCertificateCopySubjectSummary(certificate) as String? ?? "Unavailable"
		let expiry = (SecCertificateCopyNotValidAfterDate(certificate) as Date?)?.ISO8601Format() ?? "Unavailable"
		let fingerprint = SHA256.hash(data: SecCertificateCopyData(certificate) as Data)
			.map { String(format: "%02X", $0) }.joined(separator: ":")
		return [
			"\(index). \(name)",
			"Names: \(display(kSecOIDSubjectAltName) ?? name)",
			"Issuer: \(display(kSecOIDX509V1IssuerName) ?? "Unavailable")",
			"Expiry: \(expiry)",
			"SHA-256: \(fingerprint)"
		].joined(separator: "\n")
	}

	private static func propertyValues(_ value: Any?) -> [String] {
		if let text = value as? String { return [text] }
		if let nested = value as? [[String: Any]] {
			return nested.flatMap { propertyValues($0[kSecPropertyKeyValue as String]) }
		}
		return []
	}
}
