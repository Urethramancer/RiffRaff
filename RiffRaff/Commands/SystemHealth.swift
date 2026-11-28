import AppKit
import Darwin
import Foundation
import IOKit
import IOKit.ps

final class MemoryPressureMonitor {
	private let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
	private(set) var latest: String?

	init() {
		source.setEventHandler { [weak self] in
			guard let self else { return }
			let state = self.source.data
			self.latest = state.contains(.critical) ? "Critical" : state.contains(.warning) ? "Warning" : "Normal"
		}
		source.activate()
	}

	deinit { source.cancel() }
}

nonisolated struct MountedVolume: Equatable, Sendable {
	let url: URL
	let identity: String
	let name: String
	let capacity: Int?
	let freeSpace: Int?
	let ejectable: Bool

	var sizes: String {
		"\(Self.format(freeSpace)) free of \(Self.format(capacity))"
	}

	private static func format(_ bytes: Int?) -> String {
		bytes.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "Unavailable"
	}
}

nonisolated enum SystemHealth {
	enum Failure: LocalizedError {
		case message(String)
		var errorDescription: String? {
			switch self { case .message(let message): message }
		}
	}

	private static let volumeKeys: Set<URLResourceKey> = [
		.volumeNameKey, .volumeUUIDStringKey, .volumeIsEjectableKey, .volumeIsRemovableKey,
		.volumeTotalCapacityKey, .volumeAvailableCapacityKey
	]

	@concurrent static func volumes() async throws -> [MountedVolume] {
		guard let paths = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: []) else {
			throw Failure.message("macOS could not list mounted volumes.")
		}
		return try paths.compactMap { url in
			try Task.checkCancellation()
			return volume(at: url)
		}.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
	}

	static func volume(at url: URL) -> MountedVolume? {
		var status = statfs()
		let path = url.standardizedFileURL.path
		guard statfs(path, &status) == 0 else { return nil }
		var mountName = status.f_mntonname
		let mountPath = withUnsafeBytes(of: &mountName) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
		guard URL(fileURLWithPath: mountPath).standardizedFileURL.path == path else { return nil }
		var freshURL = URL(fileURLWithPath: path, isDirectory: true)
		freshURL.removeAllCachedResourceValues()
		let values = try? freshURL.resourceValues(forKeys: volumeKeys)
		let identity = "\(status.f_fsid.val.0):\(status.f_fsid.val.1):\(values?.volumeUUIDString ?? "")"
		let removable = values?.volumeIsEjectable == true || values?.volumeIsRemovable == true
		return MountedVolume(url: freshURL, identity: identity, name: values?.volumeName ?? path,
			capacity: values?.volumeTotalCapacity, freeSpace: values?.volumeAvailableCapacity,
			ejectable: removable && path != "/" && !path.hasPrefix("/System/Volumes/"))
	}

	@concurrent static func eject(_ selected: MountedVolume) async throws {
		try Task.checkCancellation()
		guard let live = volume(at: selected.url), live.identity == selected.identity else {
			throw Failure.message("The selected volume has disconnected or changed.")
		}
		guard live.ejectable else { throw Failure.message("This volume cannot be ejected.") }
		try Task.checkCancellation()
		do {
			try NSWorkspace.shared.unmountAndEjectDevice(at: live.url)
		} catch {
			guard volume(at: selected.url)?.identity == selected.identity else {
				throw Failure.message("The selected volume has disconnected or changed.")
			}
			throw Failure.message("Couldn’t eject \(selected.name). The volume may be busy. \(error.localizedDescription)")
		}
	}

	@concurrent static func memory(pressure: String?) async -> String {
		var statistics = vm_statistics64_data_t()
		var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
		let host = mach_host_self()
		defer { mach_port_deallocate(mach_task_self_, host) }
		let result = withUnsafeMutablePointer(to: &statistics) { pointer in
			pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
				host_statistics64(host, HOST_VM_INFO64, $0, &count)
			}
		}
		func size(_ bytes: UInt64) -> String {
			ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .memory)
		}
		let wired = result == KERN_SUCCESS ? size(UInt64(statistics.wire_count) * UInt64(vm_kernel_page_size)) : "Unavailable"
		let compressed = result == KERN_SUCCESS ? size(UInt64(statistics.compressor_page_count) * UInt64(vm_kernel_page_size)) : "Unavailable"
		let snapshots = await ProcessSnapshot.sample(previous: [:])
		let largest = snapshots?.values.filter { $0.residentBytes != nil }.sorted {
			if $0.residentBytes != $1.residentBytes { return ($0.residentBytes ?? 0) > ($1.residentBytes ?? 0) }
			return $0.identity.pid < $1.identity.pid
		}.prefix(5).map { "\($0.name) (PID \($0.identity.pid))  •  \(size($0.residentBytes ?? 0))" } ?? []
		let lines = [
			"Physical memory  \(size(ProcessInfo.processInfo.physicalMemory))",
			"Wired memory  \(wired)", "Compressed memory  \(compressed)",
			"Last reported pressure  \(pressure ?? "No event reported yet")", "", "Largest processes by resident memory"
		] + (largest.isEmpty ? ["Unavailable"] : largest)
		return lines.joined(separator: "\n")
	}

	@concurrent static func battery() async -> String {
		guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
			let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else {
			return "Power source information is unavailable."
		}
		let supply = (IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue() as String?) ?? "Unavailable"
		guard let battery = sources.lazy.compactMap({ IOPSGetPowerSourceDescription(snapshot, $0)?.takeUnretainedValue() as? [String: Any] })
			.first(where: { ($0[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType }) else {
			return "Power source  \(supply)\nNo internal battery reported."
		}
		let current = battery[kIOPSCurrentCapacityKey] as? Int
		let maximum = battery[kIOPSMaxCapacityKey] as? Int
		let charging = battery[kIOPSIsChargingKey] as? Bool
		let percentage = current.flatMap { current in maximum.flatMap { $0 > 0 ? Double(current) / Double($0) : nil } }
		let charge = percentage.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "Unavailable"
		let minutes = battery[charging == true ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int
		let estimate = minutes.flatMap { value in
			value >= 0 ? Duration.seconds(value * 60).formatted(.units(allowed: [.hours, .minutes], width: .wide)) : nil
		} ?? "Unavailable"
		var lines = ["Charge  \(charge)", "Power source  \(supply)",
			"Charging  \(charging.map { $0 ? "Yes" : "No" } ?? "Unavailable")",
			"\(charging == true ? "Time to full" : "Estimated runtime")  \(estimate)"]
		if let health = battery[kIOPSBatteryHealthKey] as? String { lines.append("Health  \(health)") }
		let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
		if service != 0 {
			defer { IOObjectRelease(service) }
			if let cycles = IORegistryEntryCreateCFProperty(service, "CycleCount" as CFString, kCFAllocatorDefault, 0)?
				.takeRetainedValue() as? Int { lines.append("Cycle count  \(cycles)") }
		}
		return lines.joined(separator: "\n")
	}
}
