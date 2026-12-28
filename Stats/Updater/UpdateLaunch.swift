//
//  UpdateLaunch.swift
//  Moni Lite
//

import AppKit
import CoreServices
import Darwin
import Foundation
import Security

struct UpdateInstallLocationValidator {
    static func validate(
        resolvedURL: URL?, applicationDirectories: [URL],
        metadata: (bundleIdentifier: String?, updateChannel: String?),
        isWritableDirectory: (URL) -> Bool, effectiveUserID: uid_t
    ) -> URL? {
        var info = stat()
        guard metadata.bundleIdentifier == AppBundleVerifier.expectedBundleIdentifier,
              metadata.updateChannel == "preview", let installed = resolvedURL, installed.isFileURL,
              installed.lastPathComponent == "MoniLite.app", lstat(installed.path, &info) == 0,
              info.st_mode & S_IFMT == S_IFDIR else { return nil }
        let parent = installed.deletingLastPathComponent()
        let matches = applicationDirectories.contains { $0.standardizedFileURL.path == parent.standardizedFileURL.path }
        return matches && isWritableDirectory(parent) && effectiveUserID != 0 ? installed : nil
    }
}

struct UpdateRunningApplication: Equatable {
    let pid: pid_t
    let bundleIdentifier: String?, bundleURL: URL?, executableURL: URL?
    let isFinishedLaunching: Bool, isTerminated: Bool
}

struct UpdateLaunchMatcher {
    let installedURL: URL, bundleIdentifier: String
    let replacementIdentity: UpdateTransaction.Identity
    let selfPIDs: Set<pid_t>, oldPIDs: Set<pid_t>
    let resolveInstalledURL: (URL) -> URL?, readInstalledIdentity: () -> UpdateTransaction.Identity?
    
    var isInstalledAtReplacement: Bool { self.readInstalledIdentity() == self.replacementIdentity }
    func hasRunningSameBundle(in apps: [UpdateRunningApplication]) -> Bool {
        apps.contains {
            $0.pid > 0 && !$0.isTerminated && !self.selfPIDs.contains($0.pid) &&
                $0.bundleIdentifier == self.bundleIdentifier
        }
    }
    func isVerifiedNew(_ app: UpdateRunningApplication) -> Bool {
        guard app.pid > 0, !app.isTerminated, !self.selfPIDs.contains(app.pid),
              !self.oldPIDs.contains(app.pid), app.bundleIdentifier == self.bundleIdentifier,
              self.isInstalledAtReplacement, let bundleURL = app.bundleURL, bundleURL.isFileURL,
              bundleURL.lastPathComponent == self.installedURL.lastPathComponent,
              let resolved = self.resolveInstalledURL(bundleURL),
              resolved.standardizedFileURL.path == self.installedURL.standardizedFileURL.path,
              let executable = app.executableURL, executable.isFileURL else { return false }
        let expected = bundleURL.standardizedFileURL.appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("MacOS", isDirectory: true)
            .appendingPathComponent(AppBundleVerifier.expectedExecutableName)
        return executable.standardizedFileURL.path == expected.standardizedFileURL.path
    }
    func firstVerified(in apps: [UpdateRunningApplication], preferredPID: pid_t? = nil) -> UpdateRunningApplication? {
        if let preferredPID = preferredPID,
           let match = apps.first(where: { $0.pid == preferredPID && self.isVerifiedNew($0) }) {
            return match
        }
        return apps.first(where: { self.isVerifiedNew($0) })
    }
}

struct UpdateLaunchError: Equatable {
    struct Layer: Equatable { let domain: String, code: Int }
    let layers: [Layer]
    init(_ error: Error) {
        var layers: [Layer] = []
        var visited = Set<ObjectIdentifier>()
        func append(_ error: Error, depth: Int) {
            guard depth < 16, layers.count < 32 else { return }
            let item = error as NSError
            guard visited.insert(ObjectIdentifier(item)).inserted else { return }
            layers.append(Layer(domain: item.domain, code: item.code))
            for underlying in item.underlyingErrors {
                append(underlying, depth: depth + 1)
            }
        }
        append(error, depth: 0)
        self.layers = layers
    }
}

enum UpdateLaunchErrorAssessment: Equatable { case explicitFailure, approvalRequired, alreadyLaunching, uncertain }

enum UpdateLaunchErrorClassifier {
    // LaunchServices can wrap a real integrity/format failure in a cancellation.
    // Do not direct users to Privacy & Security for damaged or revoked code.
    private static func isExplicitFailure(_ layer: UpdateLaunchError.Layer) -> Bool {
        let code = layer.code
        switch layer.domain {
        case NSOSStatusErrorDomain:
            if (Int(errSecCSUnimplemented)...Int(errSecCSRemoteSignerFailed)).contains(code) {
                return code != Int(errSecCSSignatureUntrusted) && code != Int(errSecCSCancelled)
            }
            return [
                kLSAppInTrashErr, kLSExecutableIncorrectFormat, kLSIncompatibleApplicationVersionErr,
                kLSNotAnApplicationErr, kLSApplicationNotFoundErr, kLSIncompatibleSystemVersionErr, kLSNoExecutableErr
            ].contains(where: { Int($0) == code })
        case NSCocoaErrorDomain:
            let executableErrors = CocoaError.Code.executableNotLoadable.rawValue...CocoaError.Code.executableLink.rawValue
            return executableErrors.contains(code) || [
                CocoaError.Code.fileNoSuchFile, .fileReadCorruptFile, .fileReadNoSuchFile
            ].contains(where: { $0.rawValue == code })
        case NSPOSIXErrorDomain:
            return [ENOENT, ENOEXEC, EBADMACHO, EBADARCH].contains(where: { Int($0) == code })
        default: return false
        }
    }
    
    static func assess(_ error: UpdateLaunchError?) -> UpdateLaunchErrorAssessment {
        guard let layers = error?.layers else { return .uncertain }
        if layers.contains(where: Self.isExplicitFailure) { return .explicitFailure }
        if layers.contains(where: { $0.domain == NSOSStatusErrorDomain && $0.code == Int(kLSLaunchInProgressErr) }) {
            return .alreadyLaunching
        }
        // A permission error is a hint, not proof of a Gatekeeper decision.
        let approval = layers.contains { layer in
            let code = layer.code
            switch layer.domain {
            case NSOSStatusErrorDomain:
                return [Int(kLSNoLaunchPermissionErr), Int(errSecCSSignatureUntrusted), Int(errSecCSCancelled), Int(userCanceledErr)].contains(code)
            case NSCocoaErrorDomain:
                return code == CocoaError.Code.fileReadNoPermission.rawValue || code == CocoaError.Code.userCancelled.rawValue
            case NSPOSIXErrorDomain:
                return code == Int(EACCES) || code == Int(EPERM)
            default: return false
            }
        }
        return approval ? .approvalRequired : .uncertain
    }
}

struct UpdateLaunchAttempt: Equatable {
    let pid: pid_t?, error: UpdateLaunchError?, timedOut: Bool
    static let timedOut = UpdateLaunchAttempt(pid: nil, error: nil, timedOut: true)
}

enum UpdateLaunchHoldReason: Equatable {
    case userChoseKeepBackup, launchTimedOut, launchNotStable, unverifiedInstanceRunning
    case newInstanceStillRunning, installedBundleChanged, restoreFailed, uncertainLaunch
}

enum UpdateLaunchOutcome: Equatable { case verifiedNewRunning, restoredPrevious, backupKept(UpdateLaunchHoldReason) }

@MainActor
struct UpdateLaunchEnvironment {
    let installedURL: URL, backupURL: URL
    let originalIdentity: UpdateTransaction.Identity, replacementIdentity: UpdateTransaction.Identity
    let workerPID: pid_t, oldPIDs: Set<pid_t>
    let pollNanoseconds: UInt64, observationAttempts: Int, stableChecks: Int
    let resolveInstalledURL: (URL) -> URL?
    let readRunningApplications: @MainActor (_ preferredPID: pid_t?) -> [UpdateRunningApplication]
    let readInstalledIdentity: @MainActor () -> UpdateTransaction.Identity?
    let isProcessAlive: @MainActor (_ pid: pid_t) -> Bool
    let revalidateInstallLocation: @MainActor () -> Bool
    let restoreInstalled: @MainActor () throws -> Void
    let launchApplication: @MainActor (_ url: URL, _ restored: Bool) async -> UpdateLaunchAttempt
    let prompt: @MainActor (_ canOpenSettings: Bool, _ isRunning: @escaping @MainActor () -> Bool) async -> UpdateRecoveryAction
    let sleep: @MainActor (_ nanoseconds: UInt64) async -> Void
    let cleanupVerified: @MainActor () -> Void
    let report: @MainActor (_ message: String, _ reveal: URL?) -> Void
}

@MainActor
enum UpdateLaunchCoordinator {
    private enum Observation { case stable(pid_t), crashed, unverifiedRunning, notReady }
    
    static func run(_ environment: UpdateLaunchEnvironment) async -> UpdateLaunchOutcome {
        let selfPIDs: Set<pid_t> = [getpid(), environment.workerPID]
        let matcher = UpdateLaunchMatcher(
            installedURL: environment.installedURL,
            bundleIdentifier: AppBundleVerifier.expectedBundleIdentifier,
            replacementIdentity: environment.replacementIdentity, selfPIDs: selfPIDs,
            oldPIDs: environment.oldPIDs.union(selfPIDs),
            resolveInstalledURL: environment.resolveInstalledURL,
            readInstalledIdentity: environment.readInstalledIdentity
        )
        // Repeat only after an explicit retry. A launch from System Settings
        // may have succeeded while the worker was waiting for that decision.
        while true {
            guard environment.revalidateInstallLocation(), matcher.isInstalledAtReplacement else {
                return await Self.restoreIfSafe(environment, matcher)
            }
            let existing = environment.readRunningApplications(nil)
            if let verified = matcher.firstVerified(in: existing) {
                return await Self.resolve(verified.pid, environment, matcher)
            }
            if matcher.hasRunningSameBundle(in: existing) {
                return Self.keepBackup(.unverifiedInstanceRunning, environment)
            }
            
            let attempt = await environment.launchApplication(environment.installedURL, false)
            if !attempt.timedOut, attempt.error == nil, let pid = attempt.pid {
                return await Self.resolve(pid, environment, matcher)
            }
            let immediate = environment.readRunningApplications(attempt.pid)
            if let verified = matcher.firstVerified(in: immediate, preferredPID: attempt.pid) {
                return await Self.resolve(verified.pid, environment, matcher)
            }
            if attempt.timedOut { return Self.keepBackup(.launchTimedOut, environment) }
            if matcher.hasRunningSameBundle(in: immediate) {
                return Self.keepBackup(.unverifiedInstanceRunning, environment)
            }
            guard attempt.pid == nil, let error = attempt.error else { return Self.keepBackup(.uncertainLaunch, environment) }
            let assessment = UpdateLaunchErrorClassifier.assess(error)
            switch assessment {
            case .explicitFailure:
                return await Self.restoreIfSafe(environment, matcher)
            case .alreadyLaunching:
                return await Self.resolve(nil, environment, matcher)
            case .approvalRequired, .uncertain:
                guard environment.revalidateInstallLocation(), matcher.isInstalledAtReplacement else {
                    return Self.keepBackup(.installedBundleChanged, environment)
                }
                let action = await environment.prompt(assessment == .approvalRequired) {
                    matcher.firstVerified(in: environment.readRunningApplications(nil)) != nil
                }
                switch action {
                case .started: return await Self.resolve(nil, environment, matcher)
                case .retry: continue
                case .restore: return await Self.restoreIfSafe(environment, matcher)
                case .keepBackup: return Self.keepBackup(.userChoseKeepBackup, environment)
                }
            }
        }
    }
    
    private static func resolve(
        _ pid: pid_t?, _ environment: UpdateLaunchEnvironment, _ matcher: UpdateLaunchMatcher
    ) async -> UpdateLaunchOutcome {
        switch await Self.observe(pid, environment, matcher) {
        case .stable(let pid):
            let apps = environment.readRunningApplications(pid)
            guard let app = apps.first(where: { $0.pid == pid }), matcher.isVerifiedNew(app),
                  app.isFinishedLaunching, !app.isTerminated, environment.isProcessAlive(pid),
                  environment.revalidateInstallLocation(), matcher.isInstalledAtReplacement else {
                return await Self.restoreIfSafe(environment, matcher)
            }
            environment.cleanupVerified()
            return .verifiedNewRunning
        case .crashed: return await Self.restoreIfSafe(environment, matcher)
        case .unverifiedRunning: return Self.keepBackup(.unverifiedInstanceRunning, environment)
        case .notReady: return Self.keepBackup(.launchNotStable, environment)
        }
    }
    
    private static func observe(
        _ preferredPID: pid_t?, _ environment: UpdateLaunchEnvironment, _ matcher: UpdateLaunchMatcher
    ) async -> Observation {
        var candidatePID = preferredPID
        var sawVerified = false
        var sawSameBundle = false
        var stable = 0
        let required = max(1, environment.stableChecks)
        let total = max(1, environment.observationAttempts) + required
        for index in 0..<total {
            let apps = environment.readRunningApplications(candidatePID)
            if let verified = matcher.firstVerified(in: apps, preferredPID: candidatePID) {
                if candidatePID != verified.pid { stable = 0 }
                candidatePID = verified.pid
                sawVerified = true
                stable = verified.isFinishedLaunching && environment.isProcessAlive(verified.pid) ? stable + 1 : 0
                if stable >= required { return .stable(verified.pid) }
            } else {
                stable = 0
                if let candidatePID = candidatePID,
                   apps.first(where: { $0.pid == candidatePID })?.isTerminated == true ||
                   !environment.isProcessAlive(candidatePID) {
                    return matcher.hasRunningSameBundle(in: apps) ? .unverifiedRunning : .crashed
                }
            }
            if matcher.hasRunningSameBundle(in: apps) { sawSameBundle = true }
            if index + 1 < total { await environment.sleep(environment.pollNanoseconds) }
        }
        return sawVerified || !sawSameBundle ? .notReady : .unverifiedRunning
    }
    
    private static func restoreIfSafe(
        _ environment: UpdateLaunchEnvironment, _ matcher: UpdateLaunchMatcher
    ) async -> UpdateLaunchOutcome {
        let running = environment.readRunningApplications(nil)
        if matcher.firstVerified(in: running) != nil {
            return Self.keepBackup(.newInstanceStillRunning, environment)
        }
        if matcher.hasRunningSameBundle(in: running) {
            return Self.keepBackup(.unverifiedInstanceRunning, environment)
        }
        guard environment.revalidateInstallLocation() else {
            return Self.keepBackup(.installedBundleChanged, environment)
        }
        let identity = environment.readInstalledIdentity()
        if identity == environment.replacementIdentity {
            do { try environment.restoreInstalled() } catch {
                return Self.keepBackup(.restoreFailed, environment)
            }
        } else if identity != environment.originalIdentity {
            return Self.keepBackup(.installedBundleChanged, environment)
        }
        guard environment.readInstalledIdentity() == environment.originalIdentity else {
            return Self.keepBackup(.restoreFailed, environment)
        }
        let relaunch = await environment.launchApplication(environment.installedURL, true)
        if relaunch.timedOut || relaunch.error != nil || relaunch.pid == nil {
            environment.report("Moni Lite restored the previous version but could not relaunch it.", environment.installedURL)
        }
        return .restoredPrevious
    }
    
    private static func keepBackup(
        _ reason: UpdateLaunchHoldReason, _ environment: UpdateLaunchEnvironment
    ) -> UpdateLaunchOutcome {
        environment.report("Moni Lite kept the update backup: \(reason)", environment.backupURL)
        return .backupKept(reason)
    }
}

@MainActor
enum UpdateRunningApplicationReader {
    static func snapshots(bundleIdentifier: String, preferredPID: pid_t? = nil) -> [UpdateRunningApplication] {
        var apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
        if let preferredPID = preferredPID,
           !apps.contains(where: { $0.processIdentifier == preferredPID }),
           let preferred = NSRunningApplication(processIdentifier: preferredPID),
           preferred.bundleIdentifier == bundleIdentifier { apps.append(preferred) }
        return apps.map {
            UpdateRunningApplication(
                pid: $0.processIdentifier, bundleIdentifier: $0.bundleIdentifier,
                bundleURL: $0.bundleURL, executableURL: $0.executableURL,
                isFinishedLaunching: $0.isFinishedLaunching, isTerminated: $0.isTerminated
            )
        }
    }
}

@MainActor
enum UpdateApplicationLauncher {
    private static let timeout: UInt64 = 30_000_000_000
    static func open(at app: URL, restored: Bool) async -> UpdateLaunchAttempt {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.allowsRunningApplicationSubstitution = false
        configuration.arguments = restored ? [UpdateInstaller.rolledBackFlag] : []
        return await withCheckedContinuation { continuation in
            let gate = UpdateOpenGate(continuation)
            NSWorkspace.shared.openApplication(at: app, configuration: configuration) { running, error in
                if let error = error {
                    NSLog("Moni Lite update launch failed for %@: %@", app.path, String(describing: error))
                }
                gate.finish(UpdateLaunchAttempt(
                    pid: running?.processIdentifier,
                    error: error.map { UpdateLaunchError($0) }, timedOut: false
                ))
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: Self.timeout)
                gate.finish(.timedOut)
            }
        }
    }
}

private final class UpdateOpenGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<UpdateLaunchAttempt, Never>?
    init(_ continuation: CheckedContinuation<UpdateLaunchAttempt, Never>) { self.continuation = continuation }
    func finish(_ attempt: UpdateLaunchAttempt) {
        self.lock.lock()
        guard let continuation = self.continuation else {
            self.lock.unlock()
            return
        }
        self.continuation = nil
        self.lock.unlock()
        continuation.resume(returning: attempt)
    }
}
