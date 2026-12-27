//
//  ProcessRunner.swift
//  Stats
//
//  Bounded subprocess runner used for ditto, lipo, and codesign verification.
//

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
            throw ProcessRunningError.launchFailed(executable.lastPathComponent)
        }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
            throw ProcessRunningError.timedOut(executable.lastPathComponent)
        }
        process.waitUntilExit()

        return ProcessOutput(
            status: process.terminationStatus,
            stdout: outputPipe.fileHandleForReading.readDataToEndOfFile(),
            stderr: errorPipe.fileHandleForReading.readDataToEndOfFile()
        )
    }
}
