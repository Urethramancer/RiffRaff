import AppKit
import CoreGraphics
import Foundation

nonisolated struct DisplayIdentity: Equatable, Sendable {
	let id: CGDirectDisplayID
	let vendor: UInt32
	let model: UInt32
	let serial: UInt32

	init(_ id: CGDirectDisplayID) {
		self.id = id
		vendor = CGDisplayVendorNumber(id)
		model = CGDisplayModelNumber(id)
		serial = CGDisplaySerialNumber(id)
	}

	var isOnline: Bool { CGDisplayIsOnline(id) != 0 && DisplayIdentity(id) == self }
}

nonisolated struct DisplayResolution: Equatable, Hashable, Sendable {
	let modeID: Int32
	let width: Int
	let height: Int
	let pixelWidth: Int
	let pixelHeight: Int
	let refreshRate: Double

	init(_ mode: CGDisplayMode) {
		modeID = mode.ioDisplayModeID
		width = mode.width
		height = mode.height
		pixelWidth = mode.pixelWidth
		pixelHeight = mode.pixelHeight
		refreshRate = mode.refreshRate
	}

	var description: String {
		var text = "\(width) × \(height)"
		if width != pixelWidth || height != pixelHeight { text += " (\(pixelWidth) × \(pixelHeight) pixels)" }
		if refreshRate > 0 { text += " · \(refreshRate.formatted(.number.precision(.fractionLength(0...2)))) Hz" }
		return text
	}
}

nonisolated struct DisplaySnapshot: Equatable, Sendable {
	let identity: DisplayIdentity
	let name: String
	let current: DisplayResolution?
	let modes: [DisplayResolution]
	let mirrored: Bool
}

nonisolated enum DisplayModes {
	struct Preview: Sendable {
		let display: DisplayIdentity
		let previous: DisplayResolution
		let candidate: DisplayResolution
	}

	@concurrent static func list(names: [CGDirectDisplayID: String]) async throws -> [DisplaySnapshot] {
		var count: UInt32 = 0
		guard CGGetOnlineDisplayList(0, nil, &count) == .success else {
			throw SystemHealth.Failure.message("macOS could not list displays.")
		}
		if count == 0 { return [] }
		var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
		let maximum = count
		guard CGGetOnlineDisplayList(maximum, &ids, &count) == .success else {
			throw SystemHealth.Failure.message("macOS could not read the current displays.")
		}
		return try ids.prefix(Int(count)).map { id in
			try Task.checkCancellation()
			let current = CGDisplayCopyDisplayMode(id).map(DisplayResolution.init)
			let modes = Set(allModes(id).map(DisplayResolution.init)).sorted {
				if $0.width != $1.width { return $0.width > $1.width }
				if $0.height != $1.height { return $0.height > $1.height }
				if $0.refreshRate != $1.refreshRate { return $0.refreshRate > $1.refreshRate }
				if $0.pixelWidth != $1.pixelWidth { return $0.pixelWidth > $1.pixelWidth }
				if $0.pixelHeight != $1.pixelHeight { return $0.pixelHeight > $1.pixelHeight }
				return $0.modeID < $1.modeID
			}
			return DisplaySnapshot(identity: DisplayIdentity(id), name: names[id] ??
				(CGDisplayIsBuiltin(id) != 0 ? "Built-in Display" : "Display \(id)"),
				current: current, modes: modes, mirrored: CGDisplayIsInMirrorSet(id) != 0)
		}
	}

	static func preview(_ resolution: DisplayResolution, on display: DisplayIdentity) throws -> Preview {
		guard display.isOnline, !isMirrored(display), let mode = CGDisplayCopyDisplayMode(display.id) else {
			throw SystemHealth.Failure.message("Open Displays Settings to change this display.")
		}
		let previous = DisplayResolution(mode)
		try apply(resolution, on: display, scope: .forAppOnly)
		return Preview(display: display, previous: previous, candidate: resolution)
	}

	static func keep(_ preview: Preview) throws {
		guard !isMirrored(preview.display) else {
			throw SystemHealth.Failure.message("The display configuration changed. Open Displays Settings.")
		}
		try apply(preview.candidate, on: preview.display, scope: .forSession)
	}

	static func restore(_ preview: Preview) throws {
		try apply(preview.previous, on: preview.display, scope: .forAppOnly)
	}

	private static func allModes(_ id: CGDirectDisplayID) -> [CGDisplayMode] {
		let options = [kCGDisplayShowDuplicateLowResolutionModes as String: true] as CFDictionary
		return (CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode] ?? []).filter { $0.isUsableForDesktopGUI() }
	}

	private static func isMirrored(_ display: DisplayIdentity) -> Bool {
		CGDisplayIsInMirrorSet(display.id) != 0
	}

	private static func apply(_ resolution: DisplayResolution, on display: DisplayIdentity, scope: CGConfigureOption) throws {
		guard display.isOnline, let mode = allModes(display.id).first(where: { DisplayResolution($0) == resolution }) else {
			throw SystemHealth.Failure.message("The selected display or mode is unavailable. Open Displays Settings.")
		}
		var transaction: CGDisplayConfigRef?
		guard CGBeginDisplayConfiguration(&transaction) == .success, let transaction else {
			throw SystemHealth.Failure.message("macOS could not start a display configuration.")
		}
		let configured = CGConfigureDisplayWithDisplayMode(transaction, display.id, mode, nil)
		guard configured == .success else {
			CGCancelDisplayConfiguration(transaction)
			throw SystemHealth.Failure.message("macOS rejected this display mode. Open Displays Settings.")
		}
		guard CGCompleteDisplayConfiguration(transaction, scope) == .success else {
			throw SystemHealth.Failure.message("macOS could not apply this display mode. Open Displays Settings.")
		}
	}
}
