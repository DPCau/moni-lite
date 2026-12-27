//
//  ProcessRunner.swift
//  Stats
//
//  Bounded subprocess runner used for ditto and codesign verification.
//

import Darwin
import Foundation

struct ProcessOutput {
    let status: Int32
    let stdout: Data
    let stderr: Data
    
    var combinedText: String {
        let out = String(data: self.stdout, encoding: .utf8) ?? ""
        let err = String(data: self.stderr, encoding: .utf8) ?? ""
        return out + err
    }
}

enum ProcessRunningError: Error, Equatable {
    case launchFailed(String)
    case timedOut(String)
}

protocol ProcessRunning {
    func run(_ executable: URL, arguments: [String], timeout: TimeInterval) throws -> ProcessOutput
}

struct SystemProcessRunner: ProcessRunning {
    func run(_ executable: URL, arguments: [String], timeout: TimeInterval) throws -> ProcessOutput {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment["LC_ALL"] = "C"
        environment["LANG"] = "C"
        process.environment = environment
        
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe
        
        do {
            try process.run()
        } catch {
            try? outputPipe.fileHandleForReading.close()
            try? outputPipe.fileHandleForWriting.close()
            try? errorPipe.fileHandleForReading.close()
            try? errorPipe.fileHandleForWriting.close()
            throw ProcessRunningError.launchFailed(executable.lastPathComponent)
        }
        
        // Close the parent's write ends so each reader observes EOF when the child exits.
        try? outputPipe.fileHandleForWriting.close()
        try? errorPipe.fileHandleForWriting.close()
        
        let stdoutCapture = ProcessDataCapture()
        let stderrCapture = ProcessDataCapture()
        let readGroup = DispatchGroup()
        self.drain(outputPipe.fileHandleForReading, into: stdoutCapture, group: readGroup)
        self.drain(errorPipe.fileHandleForReading, into: stderrCapture, group: readGroup)
        
        let deadline = DispatchTime.now() + max(timeout, 0)
        while process.isRunning && DispatchTime.now() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        
        var timedOut = false
        if process.isRunning {
            timedOut = true
            process.terminate()
            let terminationDeadline = DispatchTime.now() + 1
            while process.isRunning && DispatchTime.now() < terminationDeadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
            if process.isRunning && process.processIdentifier > 0 {
                _ = Darwin.kill(process.processIdentifier, SIGKILL)
            }
        }
        
        process.waitUntilExit()
        readGroup.wait()
        
        if timedOut {
            throw ProcessRunningError.timedOut(executable.lastPathComponent)
        }
        
        return ProcessOutput(
            status: process.terminationStatus,
            stdout: stdoutCapture.data,
            stderr: stderrCapture.data
        )
    }
    
    private func drain(_ handle: FileHandle, into capture: ProcessDataCapture, group: DispatchGroup) {
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer {
                try? handle.close()
                group.leave()
            }
            capture.store(handle.readDataToEndOfFile())
        }
    }
}

private final class ProcessDataCapture {
    private let lock = NSLock()
    private var storage = Data()
    
    var data: Data {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.storage
    }
    
    func store(_ data: Data) {
        self.lock.lock()
        self.storage = data
        self.lock.unlock()
    }
}
