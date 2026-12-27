//
//  AppUpdaterView.swift
//  Stats
//
//  AppKit controls for user-initiated update checks, verification status, and installation.
//

import AppKit
import Kit

@MainActor
final class AppUpdaterView: NSStackView {
    private let updater: AppUpdater
    private let checkButton = NSButton()
    private let downloadButton = NSButton()
    private let installButton = NSButton()
    private let cancelButton = NSButton()
    private let revealButton = NSButton()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let detailsLabel = NSTextField(wrappingLabelWithString: "")
    private let notesLabel = NSTextField(wrappingLabelWithString: "")
    private let signatureLabel = NSTextField(wrappingLabelWithString: "")
    private let digestLabel = NSTextField(wrappingLabelWithString: "")
    private let appleSignatureLabel = NSTextField(wrappingLabelWithString: "")
    private let fallbackLabel = NSTextField(wrappingLabelWithString: "")
    private let actionRow = NSStackView()
    private let dateFormatter: DateFormatter
    private let byteFormatter: ByteCountFormatter
    
    private let labelWidth = Constants.Settings.width - (Constants.Settings.margin * 4)
    
    init(updater: AppUpdater) {
        self.updater = updater
        self.dateFormatter = DateFormatter()
        self.byteFormatter = ByteCountFormatter()
        super.init(frame: .zero)
        
        self.translatesAutoresizingMaskIntoConstraints = false
        self.orientation = .vertical
        self.alignment = .centerX
        self.spacing = 6
        self.widthAnchor.constraint(equalToConstant: Constants.Settings.width - (Constants.Settings.margin * 2)).isActive = true
        
        self.dateFormatter.dateStyle = .medium
        self.dateFormatter.timeStyle = .none
        self.byteFormatter.countStyle = .file
        self.byteFormatter.isAdaptive = true
        
        self.configureButton(self.checkButton, title: localizedString("Check for Updates"), action: #selector(self.checkForUpdates))
        self.configureButton(self.downloadButton, title: localizedString("Download update"), action: #selector(self.downloadUpdate))
        self.configureButton(self.installButton, title: localizedString("Install and Restart"), action: #selector(self.confirmInstallAndRestart))
        self.configureButton(self.cancelButton, title: localizedString("Cancel"), action: #selector(self.cancelUpdate))
        self.configureButton(self.revealButton, title: localizedString("Show in Finder"), action: #selector(self.revealInFinder))
        
        self.statusLabel.alignment = .center
        self.statusLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        self.statusLabel.isSelectable = true
        self.statusLabel.maximumNumberOfLines = 0
        self.statusLabel.preferredMaxLayoutWidth = self.labelWidth
        
        self.detailsLabel.alignment = .center
        self.detailsLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        self.detailsLabel.textColor = .secondaryLabelColor
        self.detailsLabel.isSelectable = true
        self.detailsLabel.maximumNumberOfLines = 0
        self.detailsLabel.preferredMaxLayoutWidth = self.labelWidth
        
        self.notesLabel.alignment = .left
        self.notesLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        self.notesLabel.textColor = .secondaryLabelColor
        self.notesLabel.isSelectable = true
        self.notesLabel.maximumNumberOfLines = 5
        self.notesLabel.lineBreakMode = .byWordWrapping
        self.notesLabel.cell?.truncatesLastVisibleLine = true
        self.notesLabel.preferredMaxLayoutWidth = self.labelWidth
        
        self.configureStatusLabel(self.signatureLabel, color: .secondaryLabelColor)
        self.digestLabel.alignment = .left
        self.digestLabel.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        self.digestLabel.textColor = .secondaryLabelColor
        self.digestLabel.isSelectable = true
        self.digestLabel.maximumNumberOfLines = 0
        self.digestLabel.lineBreakMode = .byCharWrapping
        self.digestLabel.preferredMaxLayoutWidth = self.labelWidth
        
        self.configureStatusLabel(self.appleSignatureLabel, color: .secondaryLabelColor)
        self.configureStatusLabel(self.fallbackLabel, color: .secondaryLabelColor)
        
        self.actionRow.orientation = .horizontal
        self.actionRow.alignment = .centerY
        self.actionRow.spacing = 8
        self.actionRow.distribution = .gravityAreas
        self.actionRow.setViews([self.downloadButton, self.installButton, self.cancelButton, self.revealButton], in: .center)
        
        self.addArrangedSubview(self.checkButton)
        self.addArrangedSubview(self.statusLabel)
        self.addArrangedSubview(self.detailsLabel)
        self.addArrangedSubview(self.notesLabel)
        self.addArrangedSubview(self.signatureLabel)
        self.addArrangedSubview(self.digestLabel)
        self.addArrangedSubview(self.appleSignatureLabel)
        self.addArrangedSubview(self.fallbackLabel)
        self.addArrangedSubview(self.actionRow)
        
        self.updater.onStateChange = { [weak self] state in
            self?.render(state)
        }
        self.render(updater.state)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func configureButton(_ button: NSButton, title: String, action: Selector) {
        button.title = title
        button.bezelStyle = .rounded
        button.target = self
        button.action = action
    }
    
    private func configureStatusLabel(_ label: NSTextField, color: NSColor) {
        label.alignment = .left
        label.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        label.textColor = color
        label.isSelectable = true
        label.maximumNumberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.preferredMaxLayoutWidth = self.labelWidth
    }
    
    private func render(_ state: UpdateState) {
        let isBusy = state.isBusy
        self.checkButton.isEnabled = !isBusy
        
        self.detailsLabel.isHidden = true
        self.notesLabel.isHidden = true
        self.signatureLabel.isHidden = true
        self.digestLabel.isHidden = true
        self.appleSignatureLabel.isHidden = true
        self.fallbackLabel.isHidden = true
        self.actionRow.isHidden = true
        self.downloadButton.isHidden = true
        self.installButton.isHidden = true
        self.cancelButton.isHidden = true
        self.revealButton.isHidden = true
        self.downloadButton.isEnabled = false
        self.installButton.isEnabled = false
        self.cancelButton.isEnabled = false
        self.revealButton.isEnabled = false
        self.statusLabel.textColor = .labelColor
        self.appleSignatureLabel.textColor = .secondaryLabelColor
        
        switch state {
        case .idle:
            self.statusLabel.stringValue = localizedString("Not checked")
        case .checking:
            self.statusLabel.stringValue = localizedString("Checking for updates...")
            self.showCancelButton()
        case .upToDate(let version):
            self.statusLabel.stringValue = "\(localizedString("Up to date")) (\(version))"
        case .available(let release):
            self.statusLabel.stringValue = localizedString("Update available")
            self.renderRelease(release)
            self.downloadButton.isHidden = false
            self.downloadButton.isEnabled = true
            self.actionRow.isHidden = false
        case .downloading(let release):
            self.statusLabel.stringValue = localizedString("Downloading update...")
            self.renderRelease(release)
            self.showCancelButton()
        case .verifying(let release):
            self.statusLabel.stringValue = localizedString("Verifying update...")
            self.renderRelease(release)
            self.showCancelButton()
        case .verified(let release, _, let signature):
            self.statusLabel.stringValue = localizedString("Verified, ready to install")
            self.statusLabel.textColor = .systemGreen
            self.renderRelease(release)
            self.renderSecurity(signature)
            self.renderVerificationActions()
        case .installing(let release):
            self.statusLabel.stringValue = localizedString("Installing and restarting...")
            self.statusLabel.textColor = .controlAccentColor
            self.renderRelease(release)
        case .failed(let failure):
            self.statusLabel.textColor = .systemRed
            self.statusLabel.stringValue = "\(localizedString("Update failed")): \(Self.failureMessage(failure))"
        }
    }
    
    private func showCancelButton() {
        self.cancelButton.isHidden = false
        self.cancelButton.isEnabled = true
        self.actionRow.isHidden = false
    }
    
    private func renderRelease(_ release: UpdateRelease) {
        var details: [String] = [
            "\(localizedString("Version")) \(release.version)",
            "\(localizedString("Asset size")): \(self.byteFormatter.string(fromByteCount: release.assetSize))"
        ]
        if let date = release.publishedDate {
            details.insert("\(localizedString("Release date")): \(self.dateFormatter.string(from: date))", at: 1)
        }
        if release.isPreview {
            details.insert(localizedString("Preview release"), at: 1)
        }
        self.detailsLabel.stringValue = details.joined(separator: " · ")
        self.detailsLabel.isHidden = false
        
        let rawNotes = release.releaseNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawNotes.isEmpty else {
            self.notesLabel.stringValue = ""
            self.notesLabel.toolTip = nil
            return
        }
        let visibleNotes = rawNotes.count > 4_000 ? String(rawNotes.prefix(4_000)) + "…" : rawNotes
        self.notesLabel.stringValue = "\(localizedString("Release notes")): \(visibleNotes)"
        self.notesLabel.toolTip = rawNotes
        self.notesLabel.isHidden = false
    }
    
    private func renderSecurity(_ signature: CodeSignatureKind) {
        self.signatureLabel.stringValue = localizedString("Independent release signature: Ed25519 verified")
        self.signatureLabel.isHidden = false
        
        if let digest = self.updater.verifiedDigest, !digest.isEmpty {
            self.digestLabel.stringValue = "SHA-256: \(digest)"
            self.digestLabel.isHidden = false
        }
        
        switch signature {
        case .adHoc:
            self.appleSignatureLabel.stringValue = localizedString("Apple code signature: Ad-hoc (not notarized by Apple)")
            self.appleSignatureLabel.textColor = .systemOrange
        case .developerID:
            self.appleSignatureLabel.stringValue = localizedString("Apple code signature: Developer ID (notarization not checked)")
        case .other:
            self.appleSignatureLabel.stringValue = localizedString("Apple code signature: unrecognized")
            self.appleSignatureLabel.textColor = .systemOrange
        }
        self.appleSignatureLabel.isHidden = false
    }
    
    private func renderVerificationActions() {
        self.revealButton.isHidden = false
        self.revealButton.isEnabled = true
        
        if self.updater.canInstall {
            self.installButton.isHidden = false
            self.installButton.isEnabled = true
        } else {
            if self.updater.installationUnavailable {
                self.fallbackLabel.stringValue = localizedString("Automatic installation could not start. Show the verified app in Finder and replace it manually.")
            } else {
                self.fallbackLabel.stringValue = localizedString("This copy of Moni Lite cannot be updated in place. Show the verified app in Finder and replace it manually.")
            }
            self.fallbackLabel.isHidden = false
        }
        self.actionRow.isHidden = false
    }
    
    private static func failureMessage(_ failure: UpdateFailure) -> String {
        switch failure {
        case .network:
            return localizedString("The update server could not be reached.")
        case .rateLimited:
            return localizedString("The update server is temporarily limiting requests. Try again later.")
        case .invalidResponse:
            return localizedString("The update server returned an invalid response.")
        case .unsafeURL:
            return localizedString("The update URL is not allowed.")
        case .responseTooLarge:
            return localizedString("The update is too large.")
        case .sizeMismatch:
            return localizedString("The downloaded update size does not match the release metadata.")
        case .hashNotProvided:
            return localizedString("No SHA-256 hash was provided for this release.")
        case .invalidChecksum:
            return localizedString("The SHA-256 manifest is invalid.")
        case .hashMismatch:
            return localizedString("The downloaded update did not match its SHA-256 hash.")
        case .untrustedRelease:
            return localizedString("The release's independent Ed25519 signature could not be verified.")
        case .invalidArchive:
            return localizedString("The update archive failed path or ZIP safety checks.")
        case .invalidBundle:
            return localizedString("The update bundle metadata or architecture is invalid.")
        case .invalidSignature:
            return localizedString("The update's Apple code signature could not be verified.")
        case .fileSystem:
            return localizedString("The update could not be saved in the cache.")
        case .unknown:
            return localizedString("The update failed for an unexpected reason.")
        }
    }
    
    @objc private func checkForUpdates() {
        self.updater.checkForUpdates()
    }
    
    @objc private func downloadUpdate() {
        self.updater.downloadUpdate()
    }
    
    @objc private func cancelUpdate() {
        self.updater.cancel()
    }
    
    @objc private func confirmInstallAndRestart() {
        guard self.updater.canInstall,
              case .verified(let release, _, let signature) = self.updater.state else { return }
        
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "\(localizedString("Install and Restart")) — \(localizedString("Version")) \(release.version)"
        
        var paragraphs: [String] = []
        switch signature {
        case .adHoc:
            if release.isPreview {
                paragraphs.append(localizedString("This preview package is ad-hoc signed and has not been notarized by Apple."))
            } else {
                paragraphs.append(localizedString("This package is ad-hoc signed and has not been notarized by Apple."))
            }
        case .developerID:
            paragraphs.append(localizedString("This package is signed with an Apple Developer ID. Moni Lite did not check notarization."))
        case .other:
            paragraphs.append(localizedString("This package's Apple code signature is not recognized."))
        }
        paragraphs.append(localizedString("Moni Lite verified the independent Ed25519 release signature and SHA-256 digest. This is separate from Apple code signing."))
        paragraphs.append(localizedString("Moni Lite will replace the current app and restart into the new version."))
        alert.informativeText = paragraphs.joined(separator: "\n\n")
        alert.addButton(withTitle: localizedString("Install and Restart"))
        alert.addButton(withTitle: localizedString("Cancel"))
        
        guard alert.runModal() == .alertFirstButtonReturn, self.updater.canInstall else { return }
        self.updater.installAndRestart()
    }
    
    @objc private func revealInFinder() {
        _ = self.updater.revealVerifiedAppInFinder()
    }
}
