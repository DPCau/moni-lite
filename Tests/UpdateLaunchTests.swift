//
//  UpdateLaunchTests.swift
//  MoniLiteTests
//
//  Offline tests for post-swap launch validation, approval recovery and rollback.
//

import Foundation
import XCTest

@testable import MoniLite

@MainActor
final class UpdateLaunchTests: XCTestCase {
    func testValidatorRetainsPreviewApplicationLocationAndPrivilegeRestrictions() async throws {
        let root = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
            .appendingPathComponent("monilite-launch-validator-\(UUID().uuidString)", isDirectory: true)
        let app = root.appendingPathComponent("MoniLite.app", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        
        let id = AppBundleVerifier.expectedBundleIdentifier
        let writable: (URL) -> Bool = { _ in true }
        let readOnly: (URL) -> Bool = { _ in false }
        XCTAssertEqual(UpdateInstallLocationValidator.validate(
            resolvedURL: app, applicationDirectories: [root], metadata: (id, "preview"),
            isWritableDirectory: writable, effectiveUserID: 501
        ), app)
        XCTAssertNil(UpdateInstallLocationValidator.validate(
            resolvedURL: app, applicationDirectories: [root], metadata: (id, "preview"),
            isWritableDirectory: writable, effectiveUserID: 0
        ))
        XCTAssertNil(UpdateInstallLocationValidator.validate(
            resolvedURL: app, applicationDirectories: [root], metadata: (id, "stable"),
            isWritableDirectory: writable, effectiveUserID: 501
        ))
        XCTAssertNil(UpdateInstallLocationValidator.validate(
            resolvedURL: app, applicationDirectories: [root], metadata: ("com.example.other", "preview"),
            isWritableDirectory: writable, effectiveUserID: 501
        ))
        XCTAssertNil(UpdateInstallLocationValidator.validate(
            resolvedURL: app, applicationDirectories: [root], metadata: (id, "preview"),
            isWritableDirectory: readOnly, effectiveUserID: 501
        ))
        XCTAssertNil(UpdateInstallLocationValidator.validate(
            resolvedURL: app, applicationDirectories: [root.appendingPathComponent("Other", isDirectory: true)],
            metadata: (id, "preview"),
            isWritableDirectory: writable, effectiveUserID: 501
        ))
        XCTAssertNil(UpdateInstallLocationValidator.validate(
            resolvedURL: root.appendingPathComponent("Other.app", isDirectory: true), applicationDirectories: [root],
            metadata: (id, "preview"),
            isWritableDirectory: writable, effectiveUserID: 501
        ))
        
        let links = root.appendingPathComponent("Links", isDirectory: true)
        try FileManager.default.createDirectory(at: links, withIntermediateDirectories: true)
        let linkedApp = links.appendingPathComponent("MoniLite.app")
        try FileManager.default.createSymbolicLink(at: linkedApp, withDestinationURL: app)
        XCTAssertNil(UpdateInstallLocationValidator.validate(
            resolvedURL: linkedApp, applicationDirectories: [links], metadata: (id, "preview"),
            isWritableDirectory: writable, effectiveUserID: 501
        ))
    }
    
    func testErrorChainPreservesEveryDomainAndCodeIncludingMultipleUnderlyingErrors() async {
        let permission = NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))
        let signature = NSError(domain: NSOSStatusErrorDomain, code: -67061)
        let launcher = NSError(
            domain: NSOSStatusErrorDomain,
            code: -10810,
            userInfo: [NSMultipleUnderlyingErrorsKey: [signature, permission]]
        )
        let file = NSError(domain: NSCocoaErrorDomain, code: 4, userInfo: [NSUnderlyingErrorKey: launcher])
        let outer = NSError(domain: NSCocoaErrorDomain, code: 3072, userInfo: [NSUnderlyingErrorKey: file])
        
        let chain = UpdateLaunchError(outer)
        XCTAssertEqual(chain.layers.map { "\($0.domain):\($0.code)" }, [
            "\(NSCocoaErrorDomain):3072",
            "\(NSCocoaErrorDomain):4",
            "\(NSOSStatusErrorDomain):-10810",
            "\(NSOSStatusErrorDomain):-67061",
            "\(NSPOSIXErrorDomain):\(EACCES)"
        ])
    }
    
    func testInnerSignatureDamageOutranksOuterCancellation() async {
        let damaged = NSError(domain: NSOSStatusErrorDomain, code: -67061)
        let cocoaCancelled = NSError(
            domain: NSCocoaErrorDomain,
            code: 3072,
            userInfo: [NSUnderlyingErrorKey: damaged]
        )
        let statusCancelled = NSError(
            domain: NSOSStatusErrorDomain,
            code: -128,
            userInfo: [NSUnderlyingErrorKey: NSError(domain: NSOSStatusErrorDomain, code: -67054)]
        )
        
        XCTAssertEqual(UpdateLaunchErrorClassifier.assess(UpdateLaunchError(cocoaCancelled)), .explicitFailure)
        XCTAssertEqual(UpdateLaunchErrorClassifier.assess(UpdateLaunchError(statusCancelled)), .explicitFailure)
    }
    
    func testCorruptionRevocationAndBadExecutableOutrankOuterPermissionError() async {
        let failures = [
            NSError(domain: NSCocoaErrorDomain, code: 259),
            NSError(domain: NSCocoaErrorDomain, code: 3585),
            NSError(domain: NSOSStatusErrorDomain, code: -10661),
            NSError(domain: NSOSStatusErrorDomain, code: -66992),
            NSError(domain: NSOSStatusErrorDomain, code: -67026),
            NSError(domain: NSPOSIXErrorDomain, code: Int(ENOEXEC)),
            NSError(domain: NSPOSIXErrorDomain, code: Int(EBADMACHO))
        ]
        for failure in failures {
            let outer = NSError(domain: NSCocoaErrorDomain, code: 257, userInfo: [NSUnderlyingErrorKey: failure])
            XCTAssertEqual(UpdateLaunchErrorClassifier.assess(UpdateLaunchError(outer)), .explicitFailure)
        }
    }
    
    func testApprovalCoversUserCancellationPermissionsAndUntrustedSigner() async {
        let permission = NSError(
            domain: NSCocoaErrorDomain,
            code: 257,
            userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))]
        )
        let permissionDenied = NSError(
            domain: NSOSStatusErrorDomain,
            code: -10810,
            userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))]
        )
        let errors: [NSError] = [
            NSError(domain: NSOSStatusErrorDomain, code: -128),
            NSError(domain: NSCocoaErrorDomain, code: 3072),
            NSError(domain: NSOSStatusErrorDomain, code: -10826),
            NSError(domain: NSOSStatusErrorDomain, code: -66996),
            permission,
            permissionDenied
        ]
        
        for error in errors {
            XCTAssertEqual(
                UpdateLaunchErrorClassifier.assess(UpdateLaunchError(error)), .approvalRequired,
                "\(error.domain):\(error.code)"
            )
        }
    }
    
    func testNonCocoaCodeFourIsNotMissingAndUnknownErrorsStayUncertain() async {
        let nonCocoa = NSError(domain: NSPOSIXErrorDomain, code: 4)
        let custom = NSError(domain: "com.example.other", code: 4)
        let missing = NSError(domain: NSCocoaErrorDomain, code: 4)
        let alreadyLaunching = NSError(domain: NSOSStatusErrorDomain, code: -10818)
        
        XCTAssertEqual(UpdateLaunchErrorClassifier.assess(UpdateLaunchError(nonCocoa)), .uncertain)
        XCTAssertEqual(UpdateLaunchErrorClassifier.assess(UpdateLaunchError(custom)), .uncertain)
        XCTAssertEqual(UpdateLaunchErrorClassifier.assess(UpdateLaunchError(missing)), .explicitFailure)
        XCTAssertEqual(UpdateLaunchErrorClassifier.assess(UpdateLaunchError(alreadyLaunching)), .alreadyLaunching)
        XCTAssertEqual(UpdateLaunchErrorClassifier.assess(nil), .uncertain)
    }
    
    func testMalformedOrWrongSignatureIsExplicitFailureNotApproval() async {
        for code in [-67062, -67061, -67054, -66992] {
            let error = NSError(domain: NSOSStatusErrorDomain, code: code)
            XCTAssertEqual(UpdateLaunchErrorClassifier.assess(UpdateLaunchError(error)), .explicitFailure)
        }
    }
    
    func testMatcherAcceptsTranslocatedRunningCopyThatResolvesToTransactionTarget() async {
        let translocated = URL(
            fileURLWithPath: "/private/var/folders/x/AppTranslocation/ABC/d/MoniLite.app",
            isDirectory: true
        )
        var identity: UpdateTransaction.Identity? = self.replacement
        let matcher = UpdateLaunchMatcher(
            installedURL: self.installed,
            bundleIdentifier: AppBundleVerifier.expectedBundleIdentifier,
            replacementIdentity: self.replacement,
            selfPIDs: [getpid(), self.workerPID],
            oldPIDs: [getpid(), self.workerPID, self.oldPID],
            resolveInstalledURL: { url in
                url.path.contains("/AppTranslocation/") ? self.installed : url.standardizedFileURL
            },
            readInstalledIdentity: { identity }
        )
        let app = self.runningApplication(pid: 9001, bundleURL: translocated)
        
        XCTAssertTrue(matcher.isVerifiedNew(app))
        XCTAssertEqual(matcher.firstVerified(in: [app])?.pid, 9001)
        
        identity = self.original
        XCTAssertFalse(matcher.isVerifiedNew(app))
    }
    
    func testMatcherRejectsSelfOldPidWrongIdentityBundleExecutableAndLocation() async {
        var identity: UpdateTransaction.Identity? = self.replacement
        let matcher = UpdateLaunchMatcher(
            installedURL: self.installed,
            bundleIdentifier: AppBundleVerifier.expectedBundleIdentifier,
            replacementIdentity: self.replacement,
            selfPIDs: [getpid(), self.workerPID],
            oldPIDs: [getpid(), self.workerPID, self.oldPID],
            resolveInstalledURL: { url in
                url.path.contains("/AppTranslocation/") ? self.installed : url.standardizedFileURL
            },
            readInstalledIdentity: { identity }
        )
        let valid = self.runningApplication(pid: 9001)
        
        XCTAssertTrue(matcher.isVerifiedNew(valid))
        XCTAssertFalse(matcher.isVerifiedNew(self.runningApplication(pid: getpid())))
        XCTAssertFalse(matcher.isVerifiedNew(self.runningApplication(pid: self.workerPID)))
        XCTAssertFalse(matcher.isVerifiedNew(self.runningApplication(pid: self.oldPID)))
        XCTAssertFalse(matcher.isVerifiedNew(self.runningApplication(pid: 9001, bundleIdentifier: "com.example.other")))
        XCTAssertFalse(matcher.isVerifiedNew(self.runningApplication(pid: 9001, terminated: true)))
        XCTAssertFalse(matcher.isVerifiedNew(UpdateRunningApplication(
            pid: 9001, bundleIdentifier: AppBundleVerifier.expectedBundleIdentifier, bundleURL: nil,
            executableURL: self.installed.appendingPathComponent("Contents/MacOS/MoniLite"),
            isFinishedLaunching: true, isTerminated: false
        )))
        XCTAssertFalse(matcher.isVerifiedNew(self.runningApplication(pid: 9001, executableURL: URL(fileURLWithPath: "/tmp/MoniLite"))))
        XCTAssertFalse(matcher.isVerifiedNew(self.runningApplication(pid: 9001, executableURL: self.installed.appendingPathComponent("Contents/MacOS/Other"))))
        XCTAssertFalse(matcher.isVerifiedNew(self.runningApplication(
            pid: 9001, bundleURL: URL(fileURLWithPath: "/Applications/Copied.app", isDirectory: true)
        )))
        
        identity = nil
        XCTAssertFalse(matcher.isVerifiedNew(valid))
        identity = self.replacement
        XCTAssertTrue(matcher.hasRunningSameBundle(in: [self.runningApplication(pid: self.oldPID)]))
        XCTAssertFalse(matcher.hasRunningSameBundle(in: [self.runningApplication(pid: getpid())]))
        XCTAssertFalse(matcher.hasRunningSameBundle(in: [self.runningApplication(pid: 9001, bundleIdentifier: "com.example.other")]))
        XCTAssertFalse(matcher.hasRunningSameBundle(in: [self.runningApplication(pid: 9001, terminated: true)]))
    }
    
    func testApprovalThenManualTranslocatedStartIsStableBeforeCleaningBackup() async {
        let harness = LaunchHarness()
        let translocated = URL(
            fileURLWithPath: "/private/var/folders/x/AppTranslocation/09-24-53/d/MoniLite.app",
            isDirectory: true
        )
        harness.launchResults = [
            UpdateLaunchAttempt(pid: nil, error: UpdateLaunchError(NSError(domain: NSCocoaErrorDomain, code: 3072)), timedOut: false)
        ]
        harness.onPrompt = {
            harness.apps = [harness.runningApplication(pid: 9001, bundleURL: translocated)]
        }
        harness.promptResults = [.started]
        
        let outcome = await UpdateLaunchCoordinator.run(harness.environment(observationAttempts: 1, stableChecks: 3))
        
        XCTAssertEqual(outcome, .verifiedNewRunning)
        XCTAssertEqual(harness.launches.count, 1)
        XCTAssertEqual(harness.promptCalls, 1)
        XCTAssertEqual(harness.promptSettings, [true])
        XCTAssertEqual(harness.promptObservedRunning, [true])
        XCTAssertEqual(harness.sleepCalls, 2)
        XCTAssertEqual(harness.cleanupCalls, 1)
        XCTAssertGreaterThanOrEqual(harness.revalidationCalls, 2)
    }
    
    func testExistingVerifiedInstancePreventsDuplicateLaunchAndUnverifiedInstanceHoldsBackup() async {
        let verified = LaunchHarness()
        verified.apps = [verified.runningApplication(pid: 9001)]
        let resolved = await UpdateLaunchCoordinator.run(verified.environment())
        XCTAssertEqual(resolved, .verifiedNewRunning)
        XCTAssertTrue(verified.launches.isEmpty)
        XCTAssertEqual(verified.cleanupCalls, 1)
        
        let unverified = LaunchHarness()
        unverified.apps = [unverified.runningApplication(pid: unverified.oldPID)]
        let held = await UpdateLaunchCoordinator.run(unverified.environment())
        XCTAssertEqual(held, .backupKept(.unverifiedInstanceRunning))
        XCTAssertTrue(unverified.launches.isEmpty)
        XCTAssertEqual(unverified.restoreCalls, 0)
        XCTAssertEqual(unverified.cleanupCalls, 0)
        XCTAssertEqual(unverified.reports.last?.reveal, unverified.backupURL)
    }
    
    func testLaunchCrashRollsBackAndRelaunchesOldVersionWithoutDeletingBackup() async {
        let harness = LaunchHarness()
        harness.launchResults = [UpdateLaunchAttempt(pid: 9001, error: nil, timedOut: false)]
        harness.onLaunch = { _, restored in
            if !restored {
                harness.apps = [harness.runningApplication(pid: 9001, terminated: true)]
                harness.deadPIDs.insert(9001)
            }
        }
        
        let outcome = await UpdateLaunchCoordinator.run(harness.environment())
        
        XCTAssertEqual(outcome, .restoredPrevious)
        XCTAssertEqual(harness.restoreCalls, 1)
        XCTAssertEqual(harness.launches.map(\.restored), [false, true])
        XCTAssertEqual(harness.cleanupCalls, 0)
        XCTAssertTrue(harness.reports.isEmpty)
    }
    
    func testSignatureFailureRollsBackWithoutApprovalPrompt() async {
        let harness = LaunchHarness()
        let signature = NSError(domain: NSOSStatusErrorDomain, code: -67061)
        let error = NSError(domain: NSCocoaErrorDomain, code: 3072, userInfo: [NSUnderlyingErrorKey: signature])
        harness.launchResults = [UpdateLaunchAttempt(pid: nil, error: UpdateLaunchError(error), timedOut: false)]
        
        let outcome = await UpdateLaunchCoordinator.run(harness.environment())
        
        XCTAssertEqual(outcome, .restoredPrevious)
        XCTAssertEqual(harness.promptCalls, 0)
        XCTAssertEqual(harness.restoreCalls, 1)
        XCTAssertEqual(harness.launches.map(\.restored), [false, true])
        XCTAssertEqual(harness.cleanupCalls, 0)
    }
    
    func testPromptRetryDetectsManualStartInsteadOfLaunchingAgain() async {
        let harness = LaunchHarness()
        harness.launchResults = [
            UpdateLaunchAttempt(pid: nil, error: UpdateLaunchError(NSError(domain: NSOSStatusErrorDomain, code: -128)), timedOut: false)
        ]
        harness.onPrompt = {
            harness.apps = [harness.runningApplication(pid: 9001)]
        }
        harness.promptResults = [.retry]
        
        let outcome = await UpdateLaunchCoordinator.run(harness.environment())
        
        XCTAssertEqual(outcome, .verifiedNewRunning)
        XCTAssertEqual(harness.launches.count, 1)
        XCTAssertEqual(harness.promptObservedRunning, [true])
        XCTAssertEqual(harness.cleanupCalls, 1)
    }
    
    func testRetryWaitsForExplicitErrorAndDoesNotRepeatAfterTimeout() async {
        let retry = LaunchHarness()
        retry.launchResults = [
            UpdateLaunchAttempt(pid: nil, error: UpdateLaunchError(NSError(domain: NSCocoaErrorDomain, code: 3072)), timedOut: false),
            UpdateLaunchAttempt(pid: 9001, error: nil, timedOut: false)
        ]
        retry.promptResults = [.retry]
        retry.onLaunch = { _, restored in
            if !restored, retry.launches.count == 2 {
                retry.apps = [retry.runningApplication(pid: 9001)]
            }
        }
        let retried = await UpdateLaunchCoordinator.run(retry.environment())
        XCTAssertEqual(retried, .verifiedNewRunning)
        XCTAssertEqual(retry.launches.count, 2)
        XCTAssertEqual(retry.cleanupCalls, 1)
        
        let timedOut = LaunchHarness()
        timedOut.launchResults = [.timedOut]
        let held = await UpdateLaunchCoordinator.run(timedOut.environment())
        XCTAssertEqual(held, .backupKept(.launchTimedOut))
        XCTAssertEqual(timedOut.launches.count, 1)
        XCTAssertEqual(timedOut.restoreCalls, 0)
        XCTAssertEqual(timedOut.promptCalls, 0)
        XCTAssertEqual(timedOut.cleanupCalls, 0)
        XCTAssertEqual(timedOut.reports.last?.reveal, timedOut.backupURL)
    }
    
    func testUnknownLaunchErrorAllowsRecoveryWithoutSettingsOrAutomaticSecondLaunch() async {
        let harness = LaunchHarness()
        harness.launchResults = [
            UpdateLaunchAttempt(pid: nil, error: UpdateLaunchError(NSError(domain: "com.example.unknown", code: 4)), timedOut: false)
        ]
        
        let outcome = await UpdateLaunchCoordinator.run(harness.environment())
        
        XCTAssertEqual(outcome, .backupKept(.userChoseKeepBackup))
        XCTAssertEqual(harness.promptCalls, 1)
        XCTAssertEqual(harness.promptSettings, [false])
        XCTAssertEqual(harness.launches.count, 1)
        XCTAssertEqual(harness.restoreCalls, 0)
        XCTAssertEqual(harness.cleanupCalls, 0)
        XCTAssertEqual(harness.reports.last?.reveal, harness.backupURL)
    }
    
    func testRestoreChoicesNeverReplaceNewInstanceOrUnverifiedSameBundle() async {
        let runningNew = LaunchHarness()
        runningNew.launchResults = [
            UpdateLaunchAttempt(pid: nil, error: UpdateLaunchError(NSError(domain: NSOSStatusErrorDomain, code: -128)), timedOut: false)
        ]
        runningNew.onPrompt = {
            runningNew.apps = [runningNew.runningApplication(pid: 9001)]
        }
        runningNew.promptResults = [.restore]
        let keptNew = await UpdateLaunchCoordinator.run(runningNew.environment())
        XCTAssertEqual(keptNew, .backupKept(.newInstanceStillRunning))
        XCTAssertEqual(runningNew.restoreCalls, 0)
        XCTAssertEqual(runningNew.cleanupCalls, 0)
        XCTAssertEqual(runningNew.reports.last?.reveal, runningNew.backupURL)
        
        let oldRunning = LaunchHarness()
        oldRunning.launchResults = [
            UpdateLaunchAttempt(pid: nil, error: UpdateLaunchError(NSError(domain: NSOSStatusErrorDomain, code: -128)), timedOut: false)
        ]
        oldRunning.onPrompt = {
            oldRunning.apps = [oldRunning.runningApplication(pid: oldRunning.oldPID)]
        }
        oldRunning.promptResults = [.restore]
        let keptOld = await UpdateLaunchCoordinator.run(oldRunning.environment())
        XCTAssertEqual(keptOld, .backupKept(.unverifiedInstanceRunning))
        XCTAssertEqual(oldRunning.restoreCalls, 0)
        XCTAssertEqual(oldRunning.cleanupCalls, 0)
        XCTAssertEqual(oldRunning.reports.last?.reveal, oldRunning.backupURL)
    }
    
    func testRestoreFailureRevealsBackupAndInstalledIdentityChangeDoesNotCleanup() async {
        let failed = LaunchHarness()
        failed.launchResults = [.init(pid: 9001, error: nil, timedOut: false)]
        failed.onLaunch = { _, restored in
            if !restored {
                failed.apps = [failed.runningApplication(pid: 9001, terminated: true)]
                failed.deadPIDs.insert(9001)
            }
        }
        failed.restoreError = UpdateFailure.fileSystem
        let failedOutcome = await UpdateLaunchCoordinator.run(failed.environment())
        XCTAssertEqual(failedOutcome, .backupKept(.restoreFailed))
        XCTAssertEqual(failed.restoreCalls, 1)
        XCTAssertEqual(failed.launches.map(\.restored), [false])
        XCTAssertEqual(failed.cleanupCalls, 0)
        XCTAssertEqual(failed.reports.last?.reveal, failed.backupURL)
        
        let changed = LaunchHarness()
        changed.installedIdentity = UpdateTransaction.Identity(device: 7, inode: 999)
        let changedOutcome = await UpdateLaunchCoordinator.run(changed.environment())
        XCTAssertEqual(changedOutcome, .backupKept(.installedBundleChanged))
        XCTAssertEqual(changed.restoreCalls, 0)
        XCTAssertEqual(changed.cleanupCalls, 0)
        XCTAssertEqual(changed.reports.last?.reveal, changed.backupURL)
    }
    
    func testRestoreChoiceSwapsBackRelaunchesPreviousAndNeverRevealsBackup() async {
        let harness = LaunchHarness()
        harness.launchResults = [
            UpdateLaunchAttempt(pid: nil, error: UpdateLaunchError(NSError(domain: NSCocoaErrorDomain, code: 3072)), timedOut: false)
        ]
        harness.promptResults = [.restore]
        
        let outcome = await UpdateLaunchCoordinator.run(harness.environment())
        
        XCTAssertEqual(outcome, .restoredPrevious)
        XCTAssertEqual(harness.restoreCalls, 1)
        XCTAssertEqual(harness.launches.map(\.restored), [false, true])
        XCTAssertEqual(harness.cleanupCalls, 0)
        XCTAssertTrue(harness.reports.isEmpty)
    }
    
    func testNewPIDMustPassItsOwnConsecutiveStabilityChecks() async {
        let harness = LaunchHarness()
        harness.apps = [harness.runningApplication(pid: 9001)]
        harness.onSleep = { [weak harness] in
            guard let harness else { return }
            harness.apps = [harness.runningApplication(pid: pid_t(9001 + harness.sleepCalls))]
        }
        let result = await UpdateLaunchCoordinator.run(harness.environment(observationAttempts: 2, stableChecks: 2))
        XCTAssertEqual(result, .backupKept(.launchNotStable))
        XCTAssertEqual(harness.cleanupCalls, 0)
        XCTAssertEqual(harness.restoreCalls, 0)
    }
    
    func testTimedOutCallbackAcceptsOnlyAnIndependentlyVerifiedStableLaunch() async {
        let harness = LaunchHarness()
        harness.launchResults = [.timedOut]
        harness.onLaunch = { _, _ in harness.apps = [harness.runningApplication(pid: 9001)] }
        let result = await UpdateLaunchCoordinator.run(harness.environment())
        XCTAssertEqual(result, .verifiedNewRunning)
        XCTAssertEqual(harness.sleepCalls, 1)
        XCTAssertEqual(harness.launches.count, 1)
        XCTAssertEqual(harness.cleanupCalls, 1)
        XCTAssertEqual(harness.promptCalls, 0)
    }
    
    func testAmbiguousPIDAndErrorDoNotPromptRetryOrRestore() async {
        let harness = LaunchHarness()
        let error = UpdateLaunchError(NSError(domain: NSCocoaErrorDomain, code: 3072))
        harness.launchResults = [.init(pid: 9001, error: error, timedOut: false)]
        let result = await UpdateLaunchCoordinator.run(harness.environment())
        XCTAssertEqual(result, .backupKept(.uncertainLaunch))
        XCTAssertEqual(harness.promptCalls, 0)
        XCTAssertEqual(harness.launches.count, 1)
        XCTAssertEqual(harness.restoreCalls, 0)
        XCTAssertEqual(harness.cleanupCalls, 0)
    }
    
    func testUnfinishedOrUnstableInstanceNeverTriggersCleanup() async {
        let harness = LaunchHarness()
        harness.launchResults = [.init(pid: 9001, error: nil, timedOut: false)]
        harness.onLaunch = { _, restored in
            if !restored {
                harness.apps = [harness.runningApplication(pid: 9001, finished: false)]
            }
        }
        
        let outcome = await UpdateLaunchCoordinator.run(harness.environment(observationAttempts: 2, stableChecks: 2))
        
        XCTAssertEqual(outcome, .backupKept(.launchNotStable))
        XCTAssertEqual(harness.cleanupCalls, 0)
        XCTAssertEqual(harness.restoreCalls, 0)
        XCTAssertEqual(harness.reports.last?.reveal, harness.backupURL)
    }
    
    func testKeepBackupChoiceAndRevalidationFailureKeepBackupWithoutCleanup() async {
        let keep = LaunchHarness()
        keep.launchResults = [
            UpdateLaunchAttempt(pid: nil, error: UpdateLaunchError(NSError(domain: NSOSStatusErrorDomain, code: -128)), timedOut: false)
        ]
        keep.promptResults = [.keepBackup]
        let kept = await UpdateLaunchCoordinator.run(keep.environment())
        XCTAssertEqual(kept, .backupKept(.userChoseKeepBackup))
        XCTAssertEqual(keep.restoreCalls, 0)
        XCTAssertEqual(keep.cleanupCalls, 0)
        XCTAssertEqual(keep.reports.last?.reveal, keep.backupURL)
        
        let invalid = LaunchHarness()
        invalid.defaultRevalidation = false
        let invalidOutcome = await UpdateLaunchCoordinator.run(invalid.environment())
        XCTAssertEqual(invalidOutcome, .backupKept(.installedBundleChanged))
        XCTAssertTrue(invalid.launches.isEmpty)
        XCTAssertEqual(invalid.restoreCalls, 0)
        XCTAssertEqual(invalid.cleanupCalls, 0)
        XCTAssertEqual(invalid.reports.last?.reveal, invalid.backupURL)
    }
    
    func testAlreadyLaunchingWaitsWithoutStartingAnotherInstance() async {
        let harness = LaunchHarness()
        harness.launchResults = [
            UpdateLaunchAttempt(pid: nil, error: UpdateLaunchError(NSError(domain: NSOSStatusErrorDomain, code: -10818)), timedOut: false)
        ]
        
        let outcome = await UpdateLaunchCoordinator.run(harness.environment(observationAttempts: 2, stableChecks: 1))
        
        XCTAssertEqual(outcome, .backupKept(.launchNotStable))
        XCTAssertEqual(harness.launches.count, 1)
        XCTAssertEqual(harness.restoreCalls, 0)
        XCTAssertEqual(harness.cleanupCalls, 0)
        XCTAssertEqual(harness.reports.last?.reveal, harness.backupURL)
    }
    
    private var installed: URL {
        URL(fileURLWithPath: "/Applications/MoniLite.app", isDirectory: true)
    }
    
    private var original: UpdateTransaction.Identity {
        UpdateTransaction.Identity(device: 7, inode: 100)
    }
    
    private var replacement: UpdateTransaction.Identity {
        UpdateTransaction.Identity(device: 7, inode: 200)
    }
    
    private var workerPID: pid_t {
        42_424
    }
    
    private var oldPID: pid_t {
        1_111
    }
    
    private func runningApplication(
        pid: pid_t,
        bundleIdentifier: String = AppBundleVerifier.expectedBundleIdentifier,
        bundleURL: URL? = nil,
        executableURL: URL? = nil,
        finished: Bool = true
    ) -> UpdateRunningApplication {
        let bundleURL = bundleURL ?? self.installed
        let executableURL = executableURL ?? bundleURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("MacOS", isDirectory: true)
            .appendingPathComponent(AppBundleVerifier.expectedExecutableName)
        return UpdateRunningApplication(
            pid: pid, bundleIdentifier: bundleIdentifier, bundleURL: bundleURL,
            executableURL: executableURL, isFinishedLaunching: finished, isTerminated: false
        )
    }
    
    private func runningApplication(pid: pid_t, terminated: Bool) -> UpdateRunningApplication {
        UpdateRunningApplication(
            pid: pid, bundleIdentifier: AppBundleVerifier.expectedBundleIdentifier, bundleURL: self.installed,
            executableURL: self.installed.appendingPathComponent("Contents/MacOS/MoniLite"),
            isFinishedLaunching: true, isTerminated: terminated
        )
    }
}

@MainActor
private final class LaunchHarness {
    let installedURL = URL(fileURLWithPath: "/Applications/MoniLite.app", isDirectory: true)
    let backupURL = URL(fileURLWithPath: "/Applications/.monilite-update-backup", isDirectory: true)
    let originalIdentity = UpdateTransaction.Identity(device: 7, inode: 100)
    let replacementIdentity = UpdateTransaction.Identity(device: 7, inode: 200)
    let workerPID: pid_t = 42_424
    let oldPID: pid_t = 1_111
    
    var installedIdentity: UpdateTransaction.Identity?
    var apps: [UpdateRunningApplication] = []
    var deadPIDs: Set<pid_t> = []
    var defaultRevalidation = true
    var revalidationCalls = 0
    var revalidationResults: [Bool] = []
    var resolveURL: (URL) -> URL? = { url in
        url.path.contains("/AppTranslocation/")
            ? URL(fileURLWithPath: "/Applications/MoniLite.app", isDirectory: true)
            : url.standardizedFileURL
    }
    var restoreError: Error?
    var restoreCalls = 0
    var onRestore: (() -> Void)?
    var cleanupCalls = 0
    var launchResults: [UpdateLaunchAttempt] = []
    var launches: [(url: URL, restored: Bool)] = []
    var onLaunch: ((URL, Bool) -> Void)?
    var restoredLaunchResult = UpdateLaunchAttempt(pid: 8000, error: nil, timedOut: false)
    var promptResults: [UpdateRecoveryAction] = []
    var promptCalls = 0
    var promptSettings: [Bool] = []
    var promptObservedRunning: [Bool] = []
    var onPrompt: (() -> Void)?
    var sleepCalls = 0
    var onSleep: (() -> Void)?
    var reports: [(message: String, reveal: URL?)] = []
    
    init() {
        self.installedIdentity = UpdateTransaction.Identity(device: 7, inode: 200)
    }
    
    func environment(observationAttempts: Int = 1, stableChecks: Int = 2) -> UpdateLaunchEnvironment {
        UpdateLaunchEnvironment(
            installedURL: self.installedURL,
            backupURL: self.backupURL,
            originalIdentity: self.originalIdentity,
            replacementIdentity: self.replacementIdentity,
            workerPID: self.workerPID,
            oldPIDs: [self.oldPID],
            pollNanoseconds: 0,
            observationAttempts: observationAttempts,
            stableChecks: stableChecks,
            resolveInstalledURL: { [weak self] url in self?.resolveURL(url) },
            readRunningApplications: { [weak self] preferredPID in
                self?.runningApplications(preferredPID: preferredPID) ?? []
            },
            readInstalledIdentity: { [weak self] in self?.installedIdentity },
            isProcessAlive: { [weak self] pid in
                guard let self else { return false }
                return !self.deadPIDs.contains(pid)
            },
            revalidateInstallLocation: { [weak self] in self?.revalidate() ?? false },
            restoreInstalled: { [weak self] in
                guard let self else { throw UpdateFailure.fileSystem }
                try self.restore()
            },
            launchApplication: { [weak self] url, restored in
                guard let self else { return .timedOut }
                return self.launch(url: url, restored: restored)
            },
            prompt: { [weak self] canOpenSettings, isRunning in
                guard let self else { return .keepBackup }
                return await self.prompt(canOpenSettings: canOpenSettings, isRunning: isRunning)
            },
            sleep: { [weak self] _ in self?.sleep() },
            cleanupVerified: { [weak self] in self?.cleanupCalls += 1 },
            report: { [weak self] message, reveal in self?.reports.append((message, reveal)) }
        )
    }
    
    func runningApplication(pid: pid_t, bundleURL: URL? = nil, finished: Bool = true, terminated: Bool = false) -> UpdateRunningApplication {
        let bundleURL = bundleURL ?? self.installedURL
        let executableURL = bundleURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("MacOS", isDirectory: true)
            .appendingPathComponent(AppBundleVerifier.expectedExecutableName)
        return UpdateRunningApplication(
            pid: pid, bundleIdentifier: AppBundleVerifier.expectedBundleIdentifier,
            bundleURL: bundleURL, executableURL: executableURL,
            isFinishedLaunching: finished, isTerminated: terminated
        )
    }
    
    private func runningApplications(preferredPID: pid_t?) -> [UpdateRunningApplication] {
        var result = self.apps.filter { $0.bundleIdentifier == AppBundleVerifier.expectedBundleIdentifier }
        if let preferredPID, !result.contains(where: { $0.pid == preferredPID }),
           let preferred = self.apps.first(where: {
               $0.pid == preferredPID && $0.bundleIdentifier == AppBundleVerifier.expectedBundleIdentifier
           }) {
            result.append(preferred)
        }
        return result
    }
    
    private func revalidate() -> Bool {
        self.revalidationCalls += 1
        return self.revalidationResults.isEmpty ? self.defaultRevalidation : self.revalidationResults.removeFirst()
    }
    
    private func restore() throws {
        self.restoreCalls += 1
        self.onRestore?()
        if let restoreError {
            throw restoreError
        }
        if self.onRestore == nil {
            self.installedIdentity = self.originalIdentity
        }
    }
    
    private func launch(url: URL, restored: Bool) -> UpdateLaunchAttempt {
        self.launches.append((url, restored))
        self.onLaunch?(url, restored)
        if restored {
            return self.restoredLaunchResult
        }
        return self.launchResults.isEmpty ? .timedOut : self.launchResults.removeFirst()
    }
    
    private func prompt(canOpenSettings: Bool, isRunning: @escaping @MainActor () -> Bool) async -> UpdateRecoveryAction {
        self.promptCalls += 1
        self.promptSettings.append(canOpenSettings)
        self.onPrompt?()
        self.promptObservedRunning.append(isRunning())
        return self.promptResults.isEmpty ? .keepBackup : self.promptResults.removeFirst()
    }
    
    private func sleep() {
        self.sleepCalls += 1
        self.onSleep?()
    }
}
