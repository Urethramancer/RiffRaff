import Darwin
import Foundation

nonisolated struct ProcessIdentity: Hashable, Sendable {
	let pid: pid_t
	let seconds: Int
	let microseconds: Int32

	var startedAt: Date {
		Date(timeIntervalSince1970: Double(seconds) + Double(microseconds) / 1_000_000)
	}

	static func read(_ pid: pid_t) -> Self? {
		var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
		var info = kinfo_proc()
		var size = MemoryLayout<kinfo_proc>.stride
		guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0,
			  size == MemoryLayout<kinfo_proc>.stride else { return nil }
		return identity(of: info)
	}

	fileprivate static func identity(of info: kinfo_proc) -> Self {
		let time = info.kp_proc.p_starttime
		return Self(pid: info.kp_proc.p_pid, seconds: time.tv_sec, microseconds: time.tv_usec)
	}
}

nonisolated struct ProcessSnapshot: Equatable, Sendable {
	let identity: ProcessIdentity
	let parent: pid_t
	let owner: String
	let name: String
	let path: String?
	let pathRestricted: Bool
	let residentBytes: UInt64?
	let cpuTime: UInt64?
	let readingsRestricted: Bool
	let sampledAt: UInt64
	var cpuPercent: Double? = nil

	var id: String { "process:\(identity.pid):\(identity.seconds):\(identity.microseconds)" }

	static func cpuPercent(previous: Self?, current: Self) -> Double? {
		guard let previous, previous.identity == current.identity,
			  let oldTime = previous.cpuTime, let newTime = current.cpuTime, newTime >= oldTime,
			  current.sampledAt > previous.sampledAt else { return nil }
		return 100 * Double(newTime - oldTime) / Double(current.sampledAt - previous.sampledAt)
	}

	var readings: String {
		let unavailable = readingsRestricted ? "Restricted" : "Unavailable"
		let cpu = cpuPercent.map { String(format: "%.1f%%", $0) } ?? unavailable
		let memory = residentBytes.map { ByteCountFormatter.string(fromByteCount: Int64(clamping: $0), countStyle: .memory) } ?? unavailable
		return "CPU \(cpu)  •  RSS \(memory)"
	}

	var details: String {
		let start = identity.seconds > 0 ? identity.startedAt.formatted(date: .abbreviated, time: .standard) : "Unavailable"
		return [
			name, "PID \(identity.pid)  •  Parent PID \(parent)", "Owner \(owner)",
			readings, "Started \(start)", "Executable \(path ?? (pathRestricted ? "Restricted" : "Unavailable"))"
		].joined(separator: "\n")
	}

	@concurrent static func sample(previous: [ProcessIdentity: Self]) async -> [pid_t: Self]? {
		guard let table = processTable() else { return nil }
		var snapshots: [pid_t: Self] = [:]
		var ownerNames: [uid_t: String] = [:]
		for info in table where info.kp_proc.p_pid > 0 {
			if Task.isCancelled { return nil }
			let identity = ProcessIdentity.identity(of: info)
			let pid = identity.pid
			var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
			let pathCount = proc_pidpath(pid, &buffer, UInt32(buffer.count))
			let pathRestricted = pathCount <= 0 && (errno == EPERM || errno == EACCES)
			let path = pathCount > 0 ? buffer.withUnsafeBufferPointer {
				$0.baseAddress.flatMap { String(validatingUTF8: $0) }
			} : nil
			var usage = rusage_info_v0()
			let hasUsage = withUnsafeMutablePointer(to: &usage) { pointer in
				pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
					proc_pid_rusage(pid, RUSAGE_INFO_V0, $0) == 0
				}
			}
			let readingsRestricted = !hasUsage && (errno == EPERM || errno == EACCES)
			let sampledAt = DispatchTime.now().uptimeNanoseconds
			guard ProcessIdentity.read(pid) == identity else { continue }

			var command = info.kp_proc.p_comm
			let shortName = withUnsafeBytes(of: &command) {
				String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
			}
			let uid = info.kp_eproc.e_ucred.cr_uid
			let owner = ownerNames[uid] ?? ownerName(uid)
			ownerNames[uid] = owner
			var snapshot = Self(identity: identity, parent: info.kp_eproc.e_ppid,
				owner: owner, name: path.map { ($0 as NSString).lastPathComponent } ?? shortName,
				path: path, pathRestricted: pathRestricted, residentBytes: hasUsage ? usage.ri_resident_size : nil,
				cpuTime: hasUsage ? usage.ri_user_time + usage.ri_system_time : nil,
				readingsRestricted: readingsRestricted, sampledAt: sampledAt)
			snapshot.cpuPercent = cpuPercent(previous: previous[identity], current: snapshot)
			snapshots[pid] = snapshot
		}
		return snapshots
	}

	private static func ownerName(_ uid: uid_t) -> String {
		var info = passwd()
		var result: UnsafeMutablePointer<passwd>?
		var storage = [CChar](repeating: 0, count: 4096)
		return storage.withUnsafeMutableBufferPointer { buffer in
			guard getpwuid_r(uid, &info, buffer.baseAddress, buffer.count, &result) == 0,
				  result != nil, let name = info.pw_name else { return String(uid) }
			return String(cString: name)
		}
	}

	private static func processTable() -> [kinfo_proc]? {
		var mib = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
		let stride = MemoryLayout<kinfo_proc>.stride
		for _ in 0..<3 {
			var size = 0
			guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0 else { return nil }
			var entries = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 32)
			size = entries.count * stride
			if sysctl(&mib, u_int(mib.count), &entries, &size, nil, 0) == 0 {
				return Array(entries.prefix(size / stride))
			}
			guard errno == ENOMEM else { return nil }
		}
		return nil
	}
}
