import Darwin
import Foundation

/// A shell process with a private output file and a deadline for its process group.
nonisolated final class ManagedWorkflowShell: @unchecked Sendable {
	enum StopReason: Equatable, Sendable {
		case timedOut, cancelled
	}

	struct Result: Sendable {
		let output: String
		let exitCode: Int32
		let stopReason: StopReason?
	}

	let process: Process
	private let output: FileHandle
	private let lock = NSLock()
	private var stopReason: StopReason?
	private var timeout: DispatchSourceTimer?

	init(command: String, directory: URL, paths: [String]?, timeoutSeconds: Double?) throws {
		// tmpfile creates an unlinked file, so output never has a persistent path.
		guard let temporary = tmpfile() else { throw POSIXError(.EIO) }
		let fd = dup(fileno(temporary))
		fclose(temporary)
		guard fd >= 0 else { throw POSIXError(.EIO) }
		output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
		process = CommandRunnerService.shellProcess(command: command, directory: directory, paths: paths)
		process.standardOutput = output
		process.standardError = output
		try process.run()
		if let timeoutSeconds {
			let timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
			timer.schedule(deadline: .now() + timeoutSeconds)
			timer.setEventHandler { [weak self] in self?.stop(.timedOut) }
			timeout = timer
			timer.resume()
		}
	}

	func stop(_ reason: StopReason) {
		lock.withLock {
			guard stopReason == nil, process.isRunning else { return }
			stopReason = reason
			CommandRunnerService.stopProcessGroup(process, signal: SIGKILL)
		}
	}

	func waitForResult() -> Result {
		process.waitUntilExit()
		let reason = lock.withLock {
			timeout?.cancel()
			timeout = nil
			return stopReason
		}
		let size = (try? output.seekToEnd()) ?? 0
		try? output.seek(toOffset: 0)
		let data = try? output.read(upToCount: Int(clamping: size))
		let text = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
		let code: Int32
		switch reason {
		case .timedOut: code = 124
		case .cancelled: code = 130
		case nil:
			code = process.terminationReason == .uncaughtSignal ? 128 + process.terminationStatus : process.terminationStatus
		}
		return Result(output: text, exitCode: code, stopReason: reason)
	}
}
