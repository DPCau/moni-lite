//
//  AppUpdaterView.swift
//  Stats
//
//  AppKit controls for user-initiated update checks and verified package reveal.
//

import AppKit
import Kit

final class AppUpdaterView: NSStackView {
    private let updater: AppUpdater
    private let checkButton = NSButton()
    private let downloadButton = NSButton()
    private let revealButton = NSButton()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let detailsLabel = NSTextField(wrappingLabelWithString: "")
    private let notesLabel = NSTextField(wrappingLabelWithString: "")
    private let signatureLabel = NSTextField(wrappingLabelWithString: "")
    private let actionRow = NSStackView()
    private let dateFormatter: DateFormatter
    private let byteFormatter: ByteCountFormatter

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

        self.checkButton.title = localizedString("Check for Updates")
        self.checkButton.bezelStyle = .rounded
        self.checkButton.target = self
        self.checkButton.action = #selector(self.checkForUpdates)

        self.downloadButton.title = localizedString("Download update")
        self.downloadButton.bezelStyle = .rounded
        self.downloadButton.target = self
        self.downloadButton.action = #selector(self.downloadUpdate)

        self.revealButton.title = localizedString("Show in Finder")
        self.revealButton.bezelStyle = .rounded
        self.revealButton.target = self
        self.revealButton.action = #selector(self.revealInFinder)

        self.statusLabel.alignment = .center
        self.statusLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        self.statusLabel.isSelectable = true
        self.statusLabel.maximumNumberOfLines = 0
        self.statusLabel.preferredMaxLayoutWidth = Constants.Settings.width - (Constants.Settings.margin * 4)

        self.detailsLabel.alignment = .center
        self.detailsLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        self.detailsLabel.textColor = .secondaryLabelColor
        self.detailsLabel.isSelectable = true
        self.detailsLabel.maximumNumberOfLines = 0
        self.detailsLabel.preferredMaxLayoutWidth = Constants.Settings.width - (Constants.Settings.margin * 4)

        self.notesLabel.alignment = .left
        self.notesLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        self.notesLabel.textColor = .secondaryLabelColor
        self.notesLabel.isSelectable = true
        self.notesLabel.maximumNumberOfLines = 10
        self.notesLabel.lineBreakMode = .byWordWrapping
        self.notesLabel.preferredMaxLayoutWidth = Constants.Settings.width - (Constants.Settings.margin * 4)

        self.signatureLabel.alignment = .center
        self.signatureLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        self.signatureLabel.textColor = .secondaryLabelColor
        self.signatureLabel.isSelectable = true
        self.signatureLabel.maximumNumberOfLines = 0
        self.signatureLabel.preferredMaxLayoutWidth = Constants.Settings.width - (Constants.Settings.margin * 4)

        self.actionRow.orientation = .horizontal
        self.actionRow.alignment = .centerY
        self.actionRow.spacing = 8
        self.actionRow.addArrangedSubview(self.downloadButton)
        self.actionRow.addArrangedSubview(self.revealButton)

        self.addArrangedSubview(self.checkButton)
        self.addArrangedSubview(self.statusLabel)
        self.addArrangedSubview(self.detailsLabel)
        self.addArrangedSubview(self.notesLabel)
        self.addArrangedSubview(self.signatureLabel)
        self.addArrangedSubview(self.actionRow)

        self.updater.onStateChange = { [weak self] state in
            self?.render(state)
        }
        self.render(updater.state)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func render(_ state: UpdateState) {
        let isBusy = state.isBusy
        self.checkButton.isEnabled = !isBusy

        self.detailsLabel.isHidden = true
        self.notesLabel.isHidden = true
        self.signatureLabel.isHidden = true
        self.actionRow.isHidden = true
        self.downloadButton.isHidden = true
        self.revealButton.isHidden = true
        self.downloadButton.isEnabled = false
        self.revealButton.isEnabled = false
        self.statusLabel.textColor = .labelColor
        self.signatureLabel.textColor = .secondaryLabelColor

        switch state {
        case .idle:
            self.statusLabel.stringValue = localizedString("Not checked")
        case .checking:
            self.statusLabel.stringValue = localizedString("Checking for updates...")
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
        case .verifying(let release):
            self.statusLabel.stringValue = localizedString("Verifying update...")
            self.renderRelease(release)
        case .verified(let release, _, let signature):
            self.statusLabel.stringValue = localizedString("Verified, ready to install")
            self.statusLabel.textColor = .systemGreen
            self.renderRelease(release)
            self.renderSignature(signature)
            self.revealButton.isHidden = false
            self.revealButton.isEnabled = true
            self.actionRow.isHidden = false
        case .failed(let failure):
            self.statusLabel.textColor = .systemRed
            self.statusLabel.stringValue = "\(localizedString("Update failed")): \(Self.failureMessage(failure))"
        }
    }

    private func renderRelease(_ release: UpdateRelease) {
        var details: [String] = [
            "\(localizedString("Version")) \(release.version)",
            "\(localizedString("Asset size")): \(self.byteFormatter.string(fromByteCount: release.assetSize))"
        ]
        if let date = release.publishedDate {
            details.insert("\(localizedString("Release date")): \(self.dateFormatter.string(from: date))", at: 1)
        }
        self.detailsLabel.stringValue = details.joined(separator: " · ")
        self.detailsLabel.isHidden = false

        let rawNotes = release.releaseNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        let visibleNotes: String
        if rawNotes.isEmpty {
            visibleNotes = localizedString("None")
        } else if rawNotes.count > 4_000 {
            visibleNotes = String(rawNotes.prefix(4_000)) + "…"
        } else {
            visibleNotes = rawNotes
        }
        self.notesLabel.stringValue = "\(localizedString("Release notes")): \(visibleNotes)"
        self.notesLabel.toolTip = rawNotes.isEmpty ? nil : rawNotes
        self.notesLabel.isHidden = false
    }

    private func renderSignature(_ signature: CodeSignatureKind) {
        let manualNote = localizedString("Move the verified app to Applications manually; Moni Lite will not replace itself.")
        switch signature {
        case .developerID:
            self.signatureLabel.stringValue = "\(localizedString("Signature")): \(localizedString("Developer ID verified"))\n\(manualNote)"
        case .adHoc:
            self.signatureLabel.textColor = .systemOrange
            self.signatureLabel.stringValue = "\(localizedString("Signature")): \(localizedString("Ad-hoc signature (manual installation only)"))\n\(manualNote)"
        case .other:
            self.signatureLabel.stringValue = manualNote
        }
        self.signatureLabel.isHidden = false
    }

    private static func failureMessage(_ failure: UpdateFailure) -> String {
        switch failure {
        case .network:
            return localizedString("The update server could not be reached.")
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
        case .invalidArchive:
            return localizedString("The update archive failed path or ZIP safety checks.")
        case .invalidBundle:
            return localizedString("The update bundle metadata or architecture is invalid.")
        case .invalidSignature:
            return localizedString("The update code signature could not be verified.")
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

    @objc private func revealInFinder() {
        _ = self.updater.revealVerifiedAppInFinder()
    }
}
