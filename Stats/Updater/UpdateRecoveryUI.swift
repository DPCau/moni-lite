//
//  UpdateRecoveryUI.swift
//  Moni Lite
//

import AppKit
import Foundation

enum UpdateRecoveryAction: Equatable {
    case retry
    case restore
    case started
    case keepBackup
}

// Buttons are ordered so Return never restores the previous version.
enum UpdateRecoveryChoice: Equatable {
    case retry
    case openSettings
    case restore
    case keepBackup
    
    static func choices(canOpenSettings: Bool, hasRequestedSettings: Bool) -> [UpdateRecoveryChoice] {
        var choices: [UpdateRecoveryChoice] = [.retry]
        if canOpenSettings && !hasRequestedSettings {
            choices.append(.openSettings)
        }
        choices.append(.restore)
        choices.append(.keepBackup)
        return choices
    }
}

enum UpdateRecoveryPollResult: Equatable {
    case waiting
    case started
    case timedOut
}

// A running app wins over an expired timeout budget, and a timeout never retries.
struct UpdateRecoverySession {
    static let pollInterval: TimeInterval = 1
    static let defaultTimeout: TimeInterval = 300
    
    let timeout: TimeInterval
    private(set) var elapsed: TimeInterval = 0
    
    init(timeout: TimeInterval = UpdateRecoverySession.defaultTimeout) {
        self.timeout = max(0, timeout)
    }
    
    mutating func poll(isRunning: Bool, delta: TimeInterval = UpdateRecoverySession.pollInterval) -> UpdateRecoveryPollResult {
        if isRunning {
            return .started
        }
        self.elapsed += max(0, delta)
        return self.elapsed >= self.timeout ? .timedOut : .waiting
    }
}

struct UpdateRecoveryPromptModel {
    let canOpenSettings: Bool
    private(set) var hasRequestedSettings = false
    
    init(canOpenSettings: Bool) {
        self.canOpenSettings = canOpenSettings
    }
    
    var choices: [UpdateRecoveryChoice] {
        return UpdateRecoveryChoice.choices(
            canOpenSettings: self.canOpenSettings,
            hasRequestedSettings: self.hasRequestedSettings
        )
    }
    
    mutating func markSettingsRequested() {
        self.hasRequestedSettings = true
    }
    
    // Both alerts poll for a manual launch. Recheck before honoring any
    // click, so a concurrent successful launch wins even over Restore.
    mutating func run(
        isRunning: () -> Bool,
        present: (UpdateRecoveryPromptModel) -> NSApplication.ModalResponse
    ) -> UpdateRecoveryAction {
        while !isRunning() {
            let response = present(self)
            if response == UpdateRecoveryStopCode.started || isRunning() { return .started }
            guard response != UpdateRecoveryStopCode.timedOut else { return .keepBackup }
            let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            switch Self.choice(at: index, in: self.choices) {
            case .retry: return .retry
            case .restore: return .restore
            case .keepBackup, nil: return .keepBackup
            case .openSettings: self.markSettingsRequested()
            }
        }
        return .started
    }
    
    static func choice(at index: Int, in choices: [UpdateRecoveryChoice]) -> UpdateRecoveryChoice? {
        guard choices.indices.contains(index) else {
            return nil
        }
        return choices[index]
    }
}

enum UpdateRecoveryStopCode {
    static let started = NSApplication.ModalResponse(rawValue: 2_001)
    static let timedOut = NSApplication.ModalResponse(rawValue: 2_002)
}

// Runs the recovery alert's timers in the modal run loop. start() and stop()
// bracket every modal session so neither timer can leak.
@MainActor
private final class UpdateRecoveryModalCoordinator: NSObject {
    private let isRunning: @MainActor () -> Bool
    private let openSettings: (@MainActor () -> Void)?
    private var session = UpdateRecoverySession()
    private var lastCheck = Date()
    private var pollTimer: Timer?
    private var settingsTimer: Timer?
    private weak var modalWindow: NSWindow?
    
    init(
        window: NSWindow,
        isRunning: @escaping @MainActor () -> Bool,
        openSettings: (@MainActor () -> Void)?
    ) {
        self.modalWindow = window
        self.isRunning = isRunning
        self.openSettings = openSettings
        super.init()
    }
    
    func start() {
        self.lastCheck = Date()
        if self.openSettings != nil {
            let settingsTimer = Timer(
                timeInterval: 0.1,
                target: self,
                selector: #selector(self.openSettingsFromModal(_:)),
                userInfo: nil,
                repeats: false
            )
            self.settingsTimer = settingsTimer
            self.schedule(settingsTimer)
        }
        
        let pollTimer = Timer(
            timeInterval: UpdateRecoverySession.pollInterval,
            target: self,
            selector: #selector(self.pollModal(_:)),
            userInfo: nil,
            repeats: true
        )
        pollTimer.tolerance = 0.1
        self.pollTimer = pollTimer
        self.schedule(pollTimer)
    }
    
    func stop() {
        self.settingsTimer?.invalidate()
        self.settingsTimer = nil
        self.pollTimer?.invalidate()
        self.pollTimer = nil
    }
    
    private func schedule(_ timer: Timer) {
        RunLoop.main.add(timer, forMode: .modalPanel)
        RunLoop.main.add(timer, forMode: .default)
    }
    
    @objc private func openSettingsFromModal(_ timer: Timer) {
        timer.invalidate()
        self.settingsTimer = nil
        guard let window = self.modalWindow, NSApplication.shared.modalWindow === window, !self.isRunning() else { return }
        self.openSettings?()
    }
    
    @objc private func pollModal(_ timer: Timer) {
        let now = Date()
        let delta = max(0, now.timeIntervalSince(self.lastCheck))
        self.lastCheck = now
        switch self.session.poll(isRunning: self.isRunning(), delta: delta) {
        case .waiting:
            return
        case .started:
            self.finish(with: UpdateRecoveryStopCode.started)
        case .timedOut:
            self.finish(with: UpdateRecoveryStopCode.timedOut)
        }
    }
    
    // Stop only the modal session owned by this alert, never another window.
    private func finish(with response: NSApplication.ModalResponse) {
        guard let window = self.modalWindow, NSApplication.shared.modalWindow === window else {
            return
        }
        self.stop()
        NSApplication.shared.stopModal(withCode: response)
    }
}

// The swap worker has no app delegate and never calls NSApplication.run().
// NSAlert.runModal() supplies a modal run loop; no menu bar or delegate is installed.
@MainActor
enum UpdateRecoveryUI {
    private enum AlertState {
        case initial
        case waiting
        case failed
    }
    
    private static var privacySettingsURL: String {
        if #available(macOS 13, *) {
            return "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
        }
        return "x-apple.systempreferences:com.apple.preference.security?General"
    }
    
    private static var isPresenting = false
    
    static func prompt(
        canOpenSettings: Bool,
        isRunning: @escaping @MainActor () -> Bool
    ) async -> UpdateRecoveryAction {
        guard !self.isPresenting else {
            return .keepBackup
        }
        self.isPresenting = true
        defer {
            self.isPresenting = false
        }
        guard !isRunning() else {
            return .started
        }
        
        let application = NSApplication.shared
        if !application.isActive {
            application.activate(ignoringOtherApps: true)
        }
        
        var model = UpdateRecoveryPromptModel(canOpenSettings: canOpenSettings)
        return model.run(isRunning: isRunning) { state in
            let alert = self.alert(model: state, state: state.hasRequestedSettings ? .waiting : .initial)
            var openSettings: (@MainActor () -> Void)?
            if state.hasRequestedSettings {
                // Open only after the user pressed the button and the second
                // alert is visible, so it does not steal focus from Settings.
                openSettings = {
                    if !self.openPrivacySettings() {
                        alert.informativeText = self.informativeText(canOpenSettings: true, state: .failed)
                    }
                }
            }
            let coordinator = UpdateRecoveryModalCoordinator(window: alert.window, isRunning: isRunning, openSettings: openSettings)
            coordinator.start()
            defer { coordinator.stop() }
            return alert.runModal()
        }
    }
    
    private static func alert(model: UpdateRecoveryPromptModel, state: AlertState) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = NSLocalizedString("Update Recovery", comment: "Title of the update recovery prompt")
        alert.informativeText = self.informativeText(canOpenSettings: model.canOpenSettings, state: state)
        for choice in model.choices {
            alert.addButton(withTitle: self.buttonTitle(for: choice))
        }
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        return alert
    }
    
    private static func informativeText(canOpenSettings: Bool, state: AlertState) -> String {
        var paragraphs: [String] = [
            NSLocalizedString(
                "Update Recovery Message",
                comment: "Says the updated app could not open and asks the user to confirm its source"
            )
        ]
        if canOpenSettings {
            if state == .failed {
                paragraphs.append(NSLocalizedString(
                    "Update Recovery Settings Failed",
                    comment: "Says System Settings could not be opened automatically"
                ))
            }
            paragraphs.append(NSLocalizedString(
                "Update Recovery Manual Steps",
                comment: "Manual path for the unverified developer warning"
            ))
        } else {
            paragraphs.append(NSLocalizedString(
                "Update Recovery Settings Unavailable",
                comment: "The cause is unclear; do not advise overriding macOS security"
            ))
        }
        paragraphs.append(NSLocalizedString(
            "Update Recovery Return Hint",
            comment: "A manually started app will be detected; otherwise the user may retry"
        ))
        paragraphs.append(NSLocalizedString(
            "Update Recovery Safety Note",
            comment: "Warns against bypassing damaged or malicious warnings and notes no root access or automatic approval"
        ))
        return paragraphs.joined(separator: "\n\n")
    }
    
    private static func buttonTitle(for choice: UpdateRecoveryChoice) -> String {
        switch choice {
        case .retry:
            return NSLocalizedString("Retry", comment: "Button that retries launching the updated app")
        case .openSettings:
            return NSLocalizedString("Open Privacy & Security", comment: "Button that opens Privacy & Security in System Settings")
        case .restore:
            return NSLocalizedString("Restore Previous Version", comment: "Button that restores the previous app version")
        case .keepBackup:
            return NSLocalizedString("Keep Backup", comment: "Button that closes the prompt and keeps the backup")
        }
    }
    
    private static func openPrivacySettings() -> Bool {
        guard let url = URL(string: self.privacySettingsURL) else {
            return false
        }
        return NSWorkspace.shared.open(url)
    }
}
