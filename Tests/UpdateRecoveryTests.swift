//
//  UpdateRecoveryTests.swift
//  Tests
//
//  Offline tests for the update recovery prompt's polling, timeout and choices.
//

import AppKit
import XCTest

@testable import MoniLite

final class UpdateRecoverySessionTests: XCTestCase {
    func testPollReturnsStartedWithoutAdvancingElapsedTime() {
        var session = UpdateRecoverySession(timeout: 300)
        XCTAssertEqual(session.poll(isRunning: true), .started)
        XCTAssertEqual(session.elapsed, 0, accuracy: 0.0001)
    }
    
    func testPollAccumulatesElapsedTimeWhileWaiting() {
        var session = UpdateRecoverySession(timeout: 300)
        XCTAssertEqual(session.poll(isRunning: false), .waiting)
        XCTAssertEqual(session.poll(isRunning: false, delta: 9), .waiting)
        XCTAssertEqual(session.elapsed, 10, accuracy: 0.0001)
    }
    
    func testPollTimesOutAtTheDeadline() {
        var session = UpdateRecoverySession(timeout: 2)
        XCTAssertEqual(session.poll(isRunning: false), .waiting)
        XCTAssertEqual(session.poll(isRunning: false), .timedOut)
    }
    
    func testRunningAppWinsOverAnExpiredTimeout() {
        var session = UpdateRecoverySession(timeout: 2)
        XCTAssertEqual(session.poll(isRunning: false, delta: 10), .timedOut)
        XCTAssertEqual(session.poll(isRunning: true, delta: 10), .started)
    }
    
    func testPollIgnoresNegativeDeltas() {
        var session = UpdateRecoverySession(timeout: 300)
        XCTAssertEqual(session.poll(isRunning: false, delta: -5), .waiting)
        XCTAssertEqual(session.elapsed, 0, accuracy: 0.0001)
    }
    
    func testNegativeTimeoutIsClampedToZero() {
        var session = UpdateRecoverySession(timeout: -1)
        XCTAssertEqual(session.poll(isRunning: false, delta: 0), .timedOut)
    }
}

final class UpdateRecoveryPromptModelTests: XCTestCase {
    func testChoicesStartWithRetryAndEndWithKeepBackup() {
        let model = UpdateRecoveryPromptModel(canOpenSettings: true)
        XCTAssertEqual(model.choices.first, .retry)
        XCTAssertEqual(model.choices.last, .keepBackup)
        XCTAssertEqual(model.choices, [.retry, .openSettings, .restore, .keepBackup])
    }
    
    func testSettingsChoiceIsHiddenWhenSettingsCannotOpen() {
        let model = UpdateRecoveryPromptModel(canOpenSettings: false)
        XCTAssertEqual(model.choices, [.retry, .restore, .keepBackup])
        XCTAssertFalse(model.choices.contains(.openSettings))
    }
    
    func testMarkingSettingsRequestedRemovesTheSettingsChoice() {
        var model = UpdateRecoveryPromptModel(canOpenSettings: true)
        XCTAssertFalse(model.hasRequestedSettings)
        model.markSettingsRequested()
        XCTAssertTrue(model.hasRequestedSettings)
        XCTAssertEqual(model.choices, [.retry, .restore, .keepBackup])
    }
    
    func testChoiceAtIndexRejectsOutOfRangeIndexes() {
        let model = UpdateRecoveryPromptModel(canOpenSettings: false)
        XCTAssertEqual(UpdateRecoveryPromptModel.choice(at: 0, in: model.choices), .retry)
        XCTAssertEqual(UpdateRecoveryPromptModel.choice(at: 2, in: model.choices), .keepBackup)
        XCTAssertNil(UpdateRecoveryPromptModel.choice(at: 3, in: model.choices))
        XCTAssertNil(UpdateRecoveryPromptModel.choice(at: -1, in: model.choices))
    }
    
    func testInitialAlertRecognizesManualLaunchAndTimeoutWithoutRequestingSettings() {
        var model = UpdateRecoveryPromptModel(canOpenSettings: true)
        let result = model.run(isRunning: { false }, present: { state in
            XCTAssertFalse(state.hasRequestedSettings)
            return UpdateRecoveryStopCode.started
        })
        XCTAssertEqual(result, .started)
        XCTAssertEqual(model.run(isRunning: { false }, present: { _ in UpdateRecoveryStopCode.timedOut }), .keepBackup)
        XCTAssertFalse(model.hasRequestedSettings)
    }
    
    func testSettingsOpensOnlyAfterExplicitSelectionAndOnlyOnce() {
        var model = UpdateRecoveryPromptModel(canOpenSettings: true)
        var prompts = [Bool]()
        let result = model.run(isRunning: { false }, present: { state in
            prompts.append(state.hasRequestedSettings)
            return state.hasRequestedSettings ? .alertFirstButtonReturn : .alertSecondButtonReturn
        })
        XCTAssertEqual(prompts, [false, true])
        XCTAssertEqual(result, .retry)
    }
    
    func testLaunchDuringRestoreClickTakesPrecedenceAndUnexpectedResponseKeepsBackup() {
        var model = UpdateRecoveryPromptModel(canOpenSettings: false)
        var started = false
        let result = model.run(isRunning: { started }, present: { _ in
            started = true
            return .alertSecondButtonReturn
        })
        XCTAssertEqual(result, .started)
        XCTAssertEqual(model.run(isRunning: { false }, present: { _ in .alertSecondButtonReturn }), .restore)
        XCTAssertEqual(model.run(isRunning: { false }, present: { _ in .abort }), .keepBackup)
        XCTAssertFalse(model.hasRequestedSettings)
    }
}
