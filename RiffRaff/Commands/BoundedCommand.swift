import Darwin
import Foundation

nonisolated enum BoundedCommand {
	struct Output: Sendable {
		let data: Data
		let status: Int32
		let truncated: Bool
		let timedOut: Bool
		var text: String { String(decoding: data, as: UTF8.self) }
	}

	/// Runs a fixed executable with literal arguments and bounded stdout/stderr.
	@concurrent static func run(
		_ executable: String, arguments: [String], directory: URL? = nil,
		timeout: Duration = .seconds(10), byteLimit: Int = 128 * 1024,
		environment: [String: String]? = nil, input: Data? = nil, stopAtLimit: Bool = false
	) async throws -> Output {
		try Task.checkCancellation()
		let process = Process()
		let pipe = Pipe()
		let inputPipe = input.map { _ in Pipe() }
		process.executableURL = URL(fileURLWithPath: executable)
		process.arguments = arguments
		process.currentDirectoryURL = directory
		if let inputPipe {
			process.standardInput = inputPipe
		} else {
			process.standardInput = FileHandle.nullDevice
		}
		process.standardOutput = pipe
		process.standardError = pipe
		process.environment = environment

		let reader = pipe.fileHandleForReading
		defer { try? reader.close() }
		let fd = reader.fileDescriptor
		let readFlags = fcntl(fd, F_GETFL)
		guard readFlags != -1, fcntl(fd, F_SETFL, readFlags | O_NONBLOCK) != -1 else { throw POSIXError(.EIO) }
		let deadline = ContinuousClock.now + timeout
		try process.run()
		try? pipe.fileHandleForWriting.close()
		let identity = ProcessIdentity.read(process.processIdentifier)
		defer {
			if process.isRunning, let identity, ProcessIdentity.read(identity.pid) == identity {
				CommandRunnerService.stopProcessGroup(process, signal: SIGKILL)
			}
		}

		var writerHandle: FileHandle?
		if let inputPipe {
			try? inputPipe.fileHandleForReading.close()
			let writer = inputPipe.fileHandleForWriting
			let writeFD = writer.fileDescriptor
			let writeFlags = fcntl(writeFD, F_GETFL)
			guard writeFlags != -1,
				  fcntl(writeFD, F_SETFL, writeFlags | O_NONBLOCK) != -1,
				  fcntl(writeFD, F_SETNOSIGPIPE, 1) != -1 else {
				try? writer.close()
				throw POSIXError(.EIO)
			}
			if let input, !input.isEmpty {
				writerHandle = writer
			} else {
				try? writer.close()
			}
		}
		defer { try? writerHandle?.close() }

		var inputOffset = 0
		var output = Data()
		var buffer = [UInt8](repeating: 0, count: 16 * 1024)
		var truncated = false
		var eof = false
		while ContinuousClock.now < deadline {
			try Task.checkCancellation()
			var madeProgress = false

			if let input, let writer = writerHandle {
				let remaining = input.count - inputOffset
				if remaining > 0 {
					let written = input.withUnsafeBytes { rawBuffer -> Int in
						guard let base = rawBuffer.baseAddress else { return 0 }
						return Darwin.write(writer.fileDescriptor, base.advanced(by: inputOffset), remaining)
					}
					if written > 0 {
						inputOffset += written
						madeProgress = true
						if inputOffset >= input.count {
							try? writer.close()
							writerHandle = nil
						}
					} else if written < 0 {
						if errno == EPIPE {
							try? writer.close()
							writerHandle = nil
						} else if errno != EAGAIN && errno != EINTR {
							throw POSIXError(.EIO)
						}
					}
				} else {
					try? writer.close()
					writerHandle = nil
				}
			}

			let count = eof ? 0 : read(fd, &buffer, buffer.count)
			if count > 0 {
				let room = byteLimit - output.count
				output.append(contentsOf: buffer.prefix(min(count, room)))
				if count > room {
					truncated = true
					if stopAtLimit { return Output(data: output, status: 0, truncated: true, timedOut: false) }
				}
				madeProgress = true
			} else if count == 0 {
				eof = true
			} else if errno != EAGAIN && errno != EINTR {
				throw POSIXError(.EIO)
			}

			if madeProgress { continue }
			if !process.isRunning && (eof || (count < 0 && errno == EAGAIN)) {
				let status = process.terminationReason == .uncaughtSignal ? 128 + process.terminationStatus : process.terminationStatus
				return Output(data: output, status: status, truncated: truncated, timedOut: false)
			}
			try await Task.sleep(for: .milliseconds(25))
		}
		return Output(data: output, status: -1, truncated: truncated, timedOut: true)
	}
}
