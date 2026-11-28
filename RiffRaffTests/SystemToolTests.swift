import Foundation
import XCTest
@testable import RiffRaff

@MainActor
final class SystemToolTests: XCTestCase {
	func testShortcutMappingsDecodeLegacyConfigAndResolveNamedFocus() throws {
		var config = try JSONDecoder().decode(RiffRaffConfig.self, from: Data("{}".utf8))
		XCTAssertTrue(config.macOSShortcuts.isEmpty)
		let missing = SystemToolQuery.items(command: "hidden", argument: "", snapshot: nil, mappings: config.macOSShortcuts)
		XCTAssertEqual(missing?.first?.kind, .utility(.openSettings(.general)))
		config.macOSShortcuts = ["focus:deep work": "  Fixture Focus  ", "focus:off": "Fixture Off"]
		let decoded = try JSONDecoder().decode(RiffRaffConfig.self, from: JSONEncoder().encode(config))
		XCTAssertEqual(decoded.macOSShortcuts, config.macOSShortcuts)
		let configured = SystemToolQuery.items(command: "focus", argument: "Deep Work", snapshot: nil, mappings: decoded.macOSShortcuts)
		XCTAssertEqual(configured?.first?.kind, .utility(.system(.shortcut(key: "focus:deep work", name: "Fixture Focus"))))
		XCTAssertEqual(SystemToolQuery.items(command: "focus", argument: "", snapshot: nil, mappings: decoded.macOSShortcuts)?.count, 2)
	}

	func testFinderWindowAndAutomationOutcomes() throws {
		func output(_ text: String, status: Int32 = 0, timedOut: Bool = false) -> BoundedCommand.Output {
			.init(data: Data(text.utf8), status: status, truncated: false, timedOut: timedOut)
		}
		XCTAssertNoThrow(try MacShortcuts.checkFinderResult(output("ready\n")))
		XCTAssertThrowsError(try MacShortcuts.checkFinderResult(output("no-window\n"))) {
			XCTAssertTrue($0.localizedDescription.contains("Open a Finder window"))
		}
		XCTAssertThrowsError(try MacShortcuts.checkFinderResult(output("Not authorised (-1743)", status: 1))) {
			XCTAssertEqual($0 as? FinderFolder.LookupError, .permissionDenied)
		}
		XCTAssertThrowsError(try MacShortcuts.checkFinderResult(output("", timedOut: true)))
	}

	func testDisplayConfirmationRestoresOnDismissAndKeepsOnlyOnSubmit() {
		let feedback = LauncherFeedback()
		var restored = 0
		var kept = 0
		feedback.confirm("Preview", title: "Keep", cancel: { restored += 1 }) { kept += 1 }
		XCTAssertEqual(feedback.confirmationTitle, "Keep")
		feedback.show(nil)
		XCTAssertEqual(restored, 1)
		XCTAssertEqual(kept, 0)
		feedback.confirm("Preview", title: "Keep", cancel: { restored += 1 }) { kept += 1 }
		XCTAssertTrue(feedback.submitConfirmation())
		XCTAssertEqual(restored, 1)
		XCTAssertEqual(kept, 1)
	}

	func testEjectRevalidatesVolumeAndOnlyOffersActionForEligibleTargets() async throws {
		let path = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
		let disposable = MountedVolume(url: path, identity: "fixture", name: "Fixture", capacity: 8192, freeSpace: 4096, ejectable: true)
		let root = MountedVolume(url: URL(fileURLWithPath: "/"), identity: "root", name: "System", capacity: nil, freeSpace: nil, ejectable: false)
		let items = SystemToolQuery.items(command: "eject", argument: "", snapshot: .volumes([root, disposable]), mappings: [:])
		XCTAssertEqual(items?.map(\.kind), [.utility(.informational), .utility(.system(.eject(disposable))), .utility(.system(.scan(.eject)))])
		do {
			try await SystemHealth.eject(disposable)
			XCTFail("A disconnected volume must not be ejected")
		} catch {
			XCTAssertTrue(error.localizedDescription.contains("disconnected"))
		}
	}

	func testAudioScopesShowCurrentDefaultsAndFilterDevices() {
		let speakers = AudioDevice(id: 1, uid: "fixture-1", name: "Speakers", direction: .output, isDefault: true)
		let headphones = AudioDevice(id: 2, uid: "fixture-2", name: "Headphones", direction: .output, isDefault: false)
		let microphone = AudioDevice(id: 3, uid: "fixture-3", name: "Microphone", direction: .input, isDefault: false)
		let snapshot = SystemSnapshot.audio([speakers, headphones, microphone])
		let outputs = SystemToolQuery.items(command: "audio", argument: "", snapshot: snapshot, mappings: [:])
		XCTAssertEqual(outputs?.map(\.kind), [.utility(.informational), .utility(.system(.setAudio(headphones))), .utility(.system(.scan(.audio)))])
		let inputs = SystemToolQuery.items(command: "audio", argument: "input micro", snapshot: snapshot, mappings: [:])
		XCTAssertEqual(inputs?.first?.kind, .utility(.system(.setAudio(microphone))))
	}

	func testOlderOperationsCannotReplaceNewDrawerContent() async throws {
		let feedback = LauncherFeedback()
		let drawer = CommandRunnerService()
		let operations = LauncherOperations(feedback: feedback, drawer: drawer)
		let finished = expectation(description: "Result returned without replacing the new drawer")
		operations.run("Checking fixture…", work: {
			try await Task.sleep(for: .milliseconds(50))
			return "old"
		}) { value, owner in
			operations.preview(title: "Old", body: value, owner: owner)
			finished.fulfill()
		}
		drawer.showPreview(title: "New", workingDirectory: nil, output: "new")
		await fulfillment(of: [finished], timeout: 2)
		XCTAssertEqual(drawer.outputText, "new")
	}
}
