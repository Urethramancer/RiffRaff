import CoreAudio
import Foundation

nonisolated enum AudioDirection: String, CaseIterable, Sendable {
	case input, output

	var defaultSelector: AudioObjectPropertySelector {
		self == .input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice
	}

	var scope: AudioObjectPropertyScope {
		self == .input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput
	}
}

nonisolated struct AudioDevice: Equatable, Sendable {
	let id: AudioDeviceID
	let uid: String
	let name: String
	let direction: AudioDirection
	let isDefault: Bool
}

nonisolated enum AudioDevices {
	private static let system = AudioObjectID(kAudioObjectSystemObject)

	@concurrent static func list() async throws -> [AudioDevice] {
		var property = address(kAudioHardwarePropertyDevices)
		var size: UInt32 = 0
		var status = AudioObjectGetPropertyDataSize(system, &property, 0, nil, &size)
		guard status == noErr else { throw failure("list devices", status) }
		var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.stride)
		if ids.isEmpty { return [] }
		status = AudioObjectGetPropertyData(system, &property, 0, nil, &size, &ids)
		guard status == noErr else { throw failure("read devices", status) }
		return try AudioDirection.allCases.flatMap { direction in
			let current = defaultDevice(direction)
			return try ids.compactMap { id -> AudioDevice? in
				try Task.checkCancellation()
				guard hasStreams(id, direction), let uid = string(id, kAudioDevicePropertyDeviceUID) else { return nil }
				return AudioDevice(id: id, uid: uid, name: string(id, kAudioObjectPropertyName) ?? "Device \(id)",
					direction: direction, isDefault: id == current)
			}.sorted {
				if $0.isDefault != $1.isDefault { return $0.isDefault }
				return $0.name.localizedStandardCompare($1.name) == .orderedAscending
			}
		}
	}

	@concurrent static func setDefault(_ device: AudioDevice) async throws {
		try Task.checkCancellation()
		guard string(device.id, kAudioDevicePropertyDeviceUID) == device.uid, hasStreams(device.id, device.direction) else {
			throw SystemHealth.Failure.message("The selected audio device is no longer available.")
		}
		var property = address(device.direction.defaultSelector)
		var id = device.id
		let size = UInt32(MemoryLayout<AudioDeviceID>.stride)
		let status = AudioObjectSetPropertyData(system, &property, 0, nil, size, &id)
		guard status == noErr else { throw failure("set the default \(device.direction.rawValue)", status) }
	}

	private static func defaultDevice(_ direction: AudioDirection) -> AudioDeviceID? {
		var property = address(direction.defaultSelector)
		var value: AudioDeviceID = 0
		var size = UInt32(MemoryLayout<AudioDeviceID>.stride)
		return AudioObjectGetPropertyData(system, &property, 0, nil, &size, &value) == noErr ? value : nil
	}

	private static func hasStreams(_ id: AudioDeviceID, _ direction: AudioDirection) -> Bool {
		var property = address(kAudioDevicePropertyStreams, scope: direction.scope)
		var size: UInt32 = 0
		return AudioObjectGetPropertyDataSize(id, &property, 0, nil, &size) == noErr && size > 0
	}

	private static func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
		var property = address(selector)
		var value: Unmanaged<CFString>?
		var size = UInt32(MemoryLayout.size(ofValue: value))
		guard AudioObjectGetPropertyData(id, &property, 0, nil, &size, &value) == noErr else { return nil }
		return value?.takeRetainedValue() as String?
	}

	private static func address(
		_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
	) -> AudioObjectPropertyAddress {
		AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
	}

	private static func failure(_ action: String, _ status: OSStatus) -> SystemHealth.Failure {
		.message("Core Audio couldn’t \(action) (\(status)).")
	}
}
