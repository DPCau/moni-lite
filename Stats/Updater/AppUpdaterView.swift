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
    private let cacheSummary = NSTextField(labelWithString: "")
    private let cacheLocationButton = NSButton()
    private var cachePanel: UpdateCachePanel?
    private var cacheRead: Task<Void, Never>?
    private var isTrashingCache = false
    private var wasUpdaterBusy = false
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
        self.addArrangedSubview(self.cacheRow())
        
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
        self.updateActionAvailability()
        self.cachePanel?.updateBusy(state.isBusy)
        if self.wasUpdaterBusy && !state.isBusy { self.refreshCache() }
        self.wasUpdaterBusy = state.isBusy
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
        guard !self.isTrashingCache else { return }
        self.updater.checkForUpdates()
    }
    
    @objc private func downloadUpdate() {
        guard !self.isTrashingCache else { return }
        self.updater.downloadUpdate()
    }
    
    @objc private func cancelUpdate() {
        self.updater.cancel()
    }
    
    @objc private func confirmInstallAndRestart() {
        guard !self.isTrashingCache, self.updater.canInstall,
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
        
        guard alert.runModal() == .alertFirstButtonReturn, !self.isTrashingCache, self.updater.canInstall else { return }
        self.updater.installAndRestart()
    }
    
    @objc private func revealInFinder() {
        _ = self.updater.revealVerifiedAppInFinder()
    }
    
    // MARK: - Local update packages
    
    private func cacheRow() -> NSStackView {
        self.cacheSummary.font = .systemFont(ofSize: 12, weight: .medium)
        self.cacheSummary.lineBreakMode = .byTruncatingTail
        self.cacheSummary.setContentHuggingPriority(.defaultLow, for: .horizontal)
        self.cacheSummary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        self.cacheSummary.stringValue = localizedString("Loading local update packages...")
        
        let manage = NSButton(title: localizedString("Manage packages"), target: self, action: #selector(self.manageCache))
        self.configureButton(self.cacheLocationButton, title: localizedString("Show cache in Finder"), action: #selector(self.revealCache))
        self.cacheLocationButton.isEnabled = false
        for button in [manage, self.cacheLocationButton] {
            button.controlSize = .small
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        
        let row = NSStackView(views: [self.cacheSummary, manage, self.cacheLocationButton])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.distribution = .fill
        row.spacing = 6
        row.widthAnchor.constraint(equalToConstant: self.labelWidth).isActive = true
        return row
    }
    
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let window = self.window, window !== newWindow {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: window)
            NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: window)
            self.leaveSettings()
        }
        super.viewWillMove(toWindow: newWindow)
    }
    
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window = self.window else { return }
        
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(self.settingsDidBecomeKey), name: NSWindow.didBecomeKeyNotification, object: window)
        center.addObserver(self, selector: #selector(self.leaveSettings), name: NSWindow.willCloseNotification, object: window)
        self.refreshCache()
    }
    
    @objc private func settingsDidBecomeKey() {
        if self.cachePanel == nil && self.cacheRead == nil { self.refreshCache() }
    }
    
    @objc private func leaveSettings() {
        self.cacheRead?.cancel()
        self.cacheRead = nil
        self.cachePanel?.dismiss()
        self.cachePanel = nil
    }
    
    @objc private func revealCache() {
        guard let window = self.window, window.attachedSheet == nil, !self.updater.revealUpdateCache() else { return }
        let alert = NSAlert()
        alert.messageText = localizedString("Could not show the update cache in Finder.")
        alert.beginSheetModal(for: window)
    }
    
    @objc private func manageCache() {
        guard let parent = self.window, parent.attachedSheet == nil, self.cachePanel == nil else { return }
        let panel = UpdateCachePanel(parentWidth: parent.contentLayoutRect.width)
        panel.refresh = { [weak self] in self?.refreshCache() }
        panel.trash = { [weak self] entries, batch in self?.trashCache(entries, batch: batch) }
        self.cachePanel = panel
        parent.beginSheet(panel) { [weak self, weak panel] _ in
            guard let self, self.cachePanel === panel else { return }
            self.cachePanel = nil
        }
        if self.isTrashingCache {
            panel.showProgress(localizedString("Moving packages to the Trash..."))
        } else {
            self.refreshCache()
        }
    }
    
    private func refreshCache(notice: String? = nil) {
        guard self.window != nil, !self.isTrashingCache else { return }
        self.cacheRead?.cancel()
        self.cachePanel?.showProgress(localizedString("Loading local update packages..."))
        self.cacheRead = Task { [weak self, updater = self.updater] in
            guard !Task.isCancelled else { return }
            do {
                let entries = try await updater.cachedUpdates()
                guard !Task.isCancelled, let self else { return }
                let size = entries.sizeText
                self.cacheSummary.stringValue = String(format: localizedString("Local update packages: %ld · %@"), entries.count, size)
                self.cachePanel?.show(entries, busy: updater.state.isBusy, notice: notice)
            } catch {
                guard !Task.isCancelled, let self else { return }
                let error = localizedString("Could not load local update packages.")
                self.cacheSummary.stringValue = error
                self.cachePanel?.show([], busy: updater.state.isBusy, notice: [notice, error].compactMap { $0 }.joined(separator: " "))
            }
            let directory = updater.updateCacheDirectory
            self?.cacheLocationButton.isEnabled = directory != nil
            self?.cacheLocationButton.toolTip = directory?.path
            self?.cacheSummary.toolTip = directory?.path
            self?.cacheRead = nil
        }
    }
    
    private func trashCache(_ entries: [UpdateCacheEntry], batch: Bool) {
        guard !self.updater.state.isBusy, !self.isTrashingCache, self.cacheRead == nil, self.cachePanel?.sheetParent != nil else { return }
        self.isTrashingCache = true
        self.updateActionAvailability()
        self.cachePanel?.showProgress(localizedString("Moving packages to the Trash..."))
        
        // Closing the sheet may cancel an inventory read, but never a confirmed removal.
        Task { [weak self, updater = self.updater] in
            let notice: String
            do {
                let count = try await updater.trashCachedUpdates(entries, batch: batch)
                notice = String(format: localizedString("Moved %ld of %ld package(s) to the Trash."), count, entries.count)
            } catch {
                notice = localizedString("Could not move update packages to the Trash. Refresh to try again.")
            }
            guard let self else { return }
            self.isTrashingCache = false
            self.updateActionAvailability()
            self.refreshCache(notice: notice)
        }
    }
    
    private func updateActionAvailability() {
        let enabled = !self.updater.state.isBusy && !self.isTrashingCache
        self.checkButton.isEnabled = enabled
        self.downloadButton.isEnabled = enabled && !self.downloadButton.isHidden
        self.installButton.isEnabled = enabled && !self.installButton.isHidden && self.updater.canInstall
    }
}

private extension Array where Element == UpdateCacheEntry {
    var sizeText: String {
        ByteCountFormatter.string(fromByteCount: self.totalBytes, countStyle: .file)
    }
    
    private var totalBytes: Int64 {
        self.reduce(Int64(0)) { total, entry in
            let (sum, overflow) = total.addingReportingOverflow(Swift.max(0, entry.byteCount))
            return overflow ? Int64.max : sum
        }
    }
}

private extension UpdateCacheStatus {
    var displayTitle: String {
        switch self {
        case .old: return localizedString("Cache status: Old")
        case .current: return localizedString("Cache status: Current")
        case .duplicate: return localizedString("Cache status: Duplicate")
        case .pending: return localizedString("Cache status: Pending")
        case .inUse: return localizedString("Cache status: In use")
        case .unknown: return localizedString("Cache status: Unknown")
        }
    }
}

// MARK: - Local package manager

@MainActor
private final class UpdateCachePanel: NSPanel, NSTableViewDataSource, NSTableViewDelegate {
    var refresh: (() -> Void)?
    var trash: (([UpdateCacheEntry], Bool) -> Void)?
    
    private let versionFilter = NSPopUpButton()
    private let statusFilter = NSPopUpButton()
    private let refreshButton = NSButton()
    private let batchButton = NSButton()
    private let message = NSTextField(wrappingLabelWithString: "")
    private let table = NSTableView()
    private let statuses: [UpdateCacheStatus] = [.old, .current, .duplicate, .pending, .inUse, .unknown]
    private var entries: [UpdateCacheEntry] = []
    private var visibleEntries: [UpdateCacheEntry] = []
    private var batchEntries: [UpdateCacheEntry] = []
    private var busy = false
    private var loading = true
    
    init(parentWidth: CGFloat) {
        let width = min(580, max(360, parentWidth - 24))
        let frame = NSRect(x: 0, y: 0, width: width, height: 384)
        super.init(contentRect: frame, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        self.title = localizedString("Local update packages")
        self.contentMinSize = NSSize(width: 360, height: 280)
        self.isReleasedWhenClosed = false
        self.hidesOnDeactivate = false
        self.configureLayout()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    @objc func dismiss() {
        if let confirmation = self.attachedSheet {
            self.endSheet(confirmation, returnCode: .cancel)
        }
        self.sheetParent?.endSheet(self)
    }
    
    override func cancelOperation(_ sender: Any?) {
        self.dismiss()
    }
    
    private func configureLayout() {
        guard let content = self.contentView else { return }
        let scroll = self.makeList()
        let filters = self.makeFilters()
        let actions = self.makeActions()
        self.message.font = .systemFont(ofSize: 11)
        self.message.textColor = .secondaryLabelColor
        self.message.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        self.message.setContentCompressionResistancePriority(.required, for: .vertical)
        let stack = NSStackView(views: [filters, scroll, self.message, actions])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
            filters.widthAnchor.constraint(equalTo: stack.widthAnchor),
            actions.widthAnchor.constraint(equalTo: stack.widthAnchor),
            self.message.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 92)
        ])
    }
    
    private func makeFilters() -> NSStackView {
        self.versionFilter.addItem(withTitle: localizedString("All versions"))
        self.statusFilter.addItem(withTitle: localizedString("All statuses"))
        self.statuses.forEach { self.statusFilter.addItem(withTitle: $0.displayTitle) }
        for filter in [self.versionFilter, self.statusFilter] {
            filter.target = self
            filter.action = #selector(self.filterChanged)
            filter.controlSize = .small
            filter.cell?.lineBreakMode = .byTruncatingTail
            filter.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        self.versionFilter.setAccessibilityLabel(localizedString("Version"))
        self.statusFilter.setAccessibilityLabel(localizedString("Status"))
        self.refreshButton.title = localizedString("Refresh")
        self.refreshButton.bezelStyle = .rounded
        self.refreshButton.controlSize = .small
        self.refreshButton.target = self
        self.refreshButton.action = #selector(self.refreshClicked)
        self.refreshButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = NSStackView(views: [self.versionFilter, self.statusFilter, self.refreshButton])
        row.alignment = .centerY
        self.versionFilter.widthAnchor.constraint(equalTo: self.statusFilter.widthAnchor).isActive = true
        return row
    }
    
    private func makeActions() -> NSStackView {
        self.batchButton.title = localizedString("Clean filtered old and duplicate packages")
        self.batchButton.bezelStyle = .rounded
        self.batchButton.controlSize = .small
        self.batchButton.target = self
        self.batchButton.action = #selector(self.trashFiltered)
        let close = NSButton(title: localizedString("Close"), target: self, action: #selector(self.dismiss))
        close.keyEquivalent = "\u{1b}"
        close.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = NSStackView(views: [self.batchButton, NSView(), close])
        row.alignment = .centerY
        return row
    }
    
    private func makeList() -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        self.table.headerView = nil
        self.table.style = .plain
        self.table.rowHeight = 48
        self.table.intercellSpacing = NSSize(width: 0, height: 1)
        self.table.usesAlternatingRowBackgroundColors = true
        self.table.allowsColumnReordering = false
        self.table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        self.table.autoresizingMask = [.width]
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("package"))
        column.resizingMask = .autoresizingMask
        column.minWidth = 1
        self.table.addTableColumn(column)
        self.table.delegate = self
        self.table.dataSource = self
        scroll.documentView = self.table
        return scroll
    }
    
    // MARK: - Inventory and filters
    
    func showProgress(_ text: String) {
        self.loading = true
        self.message.stringValue = text
        self.updateControls()
    }
    
    func show(_ entries: [UpdateCacheEntry], busy: Bool, notice: String?) {
        self.busy = busy
        self.loading = false
        self.entries = entries
        let previous = self.versionFilter.titleOfSelectedItem
        self.versionFilter.removeAllItems()
        self.versionFilter.addItem(withTitle: localizedString("All versions"))
        var versions = Set<String>()
        for entry in entries where versions.insert(entry.versionTitle).inserted {
            self.versionFilter.addItem(withTitle: entry.versionTitle)
        }
        if let previous, versions.contains(previous) {
            self.versionFilter.selectItem(withTitle: previous)
        }
        
        self.filterChanged()
        if let notice { self.message.stringValue = notice }
    }
    
    func updateBusy(_ busy: Bool) {
        self.busy = busy
        if busy, let confirmation = self.attachedSheet {
            self.endSheet(confirmation, returnCode: .cancel)
        }
        self.updateControls()
    }
    
    @objc private func refreshClicked() {
        self.refresh?()
    }
    
    @objc private func filterChanged() {
        let version = self.versionFilter.indexOfSelectedItem > 0 ? self.versionFilter.titleOfSelectedItem : nil
        let index = self.statusFilter.indexOfSelectedItem - 1
        let status = self.statuses.indices.contains(index) ? self.statuses[index] : nil
        self.versionFilter.toolTip = version
        self.visibleEntries = self.entries.filter {
            (version == nil || $0.versionTitle == version) && (status == nil || $0.status == status)
        }
        self.batchEntries = self.visibleEntries.filter(\.canBatch)
        self.updateControls()
        
        if self.entries.isEmpty {
            self.message.stringValue = localizedString("No local update packages.")
        } else if self.visibleEntries.isEmpty {
            self.message.stringValue = localizedString("No packages match these filters.")
        } else if self.batchEntries.isEmpty {
            self.message.stringValue = localizedString("Only old and duplicate packages can be cleaned in batches.")
        } else {
            self.message.stringValue = String(format: localizedString("Eligible in this list: %ld · %@"), self.batchEntries.count, self.batchEntries.sizeText)
        }
    }
    
    private func updateControls() {
        self.refreshButton.isEnabled = !self.loading
        self.versionFilter.isEnabled = !self.loading && !self.entries.isEmpty
        self.statusFilter.isEnabled = self.versionFilter.isEnabled
        self.batchButton.isEnabled = !self.loading && !self.busy && !self.batchEntries.isEmpty
        self.table.reloadData()
    }
    
    func numberOfRows(in tableView: NSTableView) -> Int {
        self.visibleEntries.count
    }
    
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard self.visibleEntries.indices.contains(row) else { return nil }
        let id = NSUserInterfaceItemIdentifier("packageRow")
        let cell = tableView.makeView(withIdentifier: id, owner: self) as? UpdateCacheRow ?? UpdateCacheRow()
        cell.identifier = id
        cell.configure(self.visibleEntries[row], enabled: !self.loading && !self.busy)
        cell.button.target = self
        cell.button.action = #selector(self.trashItem(_:))
        return cell
    }
    
    @objc private func trashItem(_ sender: NSButton) {
        let row = self.table.row(for: sender)
        guard self.visibleEntries.indices.contains(row), self.visibleEntries[row].canTrash else { return }
        self.confirmTrash([self.visibleEntries[row]], batch: false)
    }
    
    @objc private func trashFiltered() {
        self.confirmTrash(self.batchEntries, batch: true)
    }
    
    private func confirmTrash(_ selection: [UpdateCacheEntry], batch: Bool) {
        guard let first = selection.first, !self.loading, !self.busy, self.attachedSheet == nil, self.sheetParent != nil else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = localizedString("Move update packages to Trash?")
        let versions = Set(selection.map(\.versionTitle))
        let version = versions.count == 1 ? first.versionTitle : localizedString("Multiple versions")
        let status = self.statuses.filter { status in selection.contains { $0.status == status } }.map(\.displayTitle)
        let details = [version, status.joined(separator: " / ")].joined(separator: " · ")
        let scope = String(format: localizedString("Packages: %ld · Up to %@"), selection.count, selection.sizeText)
        alert.informativeText = [details, scope].joined(separator: "\n")
        if first.status == .current {
            alert.informativeText += "\n" + localizedString("Removing this cached copy does not uninstall Moni Lite.")
        }
        
        let cancel = alert.addButton(withTitle: localizedString("Cancel"))
        let remove = alert.addButton(withTitle: localizedString("Move to Trash"))
        remove.hasDestructiveAction = true
        remove.keyEquivalent = ""
        cancel.keyEquivalent = "\r"
        alert.beginSheetModal(for: self) { [weak self] response in
            guard response == .alertSecondButtonReturn, let self, self.sheetParent != nil, !self.loading, !self.busy,
                  batch ? self.batchEntries == selection : self.visibleEntries.contains(first) else { return }
            self.trash?(selection, batch)
        }
    }
}

private extension UpdateCacheEntry {
    var versionTitle: String {
        self.version?.description ?? localizedString("Unknown version")
    }
    
    var contentsTitle: String {
        switch (self.hasArchive, self.hasApp) {
        case (true, true): return localizedString("ZIP and extracted app")
        case (true, false): return "ZIP"
        case (false, true): return localizedString("Extracted app")
        case (false, false): return ""
        }
    }
}

@MainActor
private final class UpdateCacheRow: NSTableCellView {
    let button = NSButton()
    private let version = NSTextField(labelWithString: "")
    private let date = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private let size = NSTextField(labelWithString: "")
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.button.bezelStyle = .rounded
        self.button.controlSize = .small
        self.button.setContentCompressionResistancePriority(.required, for: .horizontal)
        self.version.font = .systemFont(ofSize: 12, weight: .medium)
        self.status.font = .systemFont(ofSize: 12)
        self.date.font = .systemFont(ofSize: 11)
        self.size.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        self.date.textColor = .secondaryLabelColor
        self.size.textColor = .secondaryLabelColor
        for label in [self.version, self.date] {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        
        let details = NSStackView(views: [self.version, self.date])
        let info = NSStackView(views: [self.status, self.size])
        for group in [details, info] {
            group.orientation = .vertical
            group.alignment = .leading
            group.spacing = 2
        }
        details.setContentHuggingPriority(.defaultLow, for: .horizontal)
        details.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [details, info, self.button])
        row.distribution = .fill
        row.alignment = .centerY
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        self.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: self.leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: self.trailingAnchor, constant: -8),
            row.centerYAnchor.constraint(equalTo: self.centerYAnchor),
            info.widthAnchor.constraint(equalToConstant: 76),
            self.button.widthAnchor.constraint(equalToConstant: 104)
        ])
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func configure(_ entry: UpdateCacheEntry, enabled: Bool) {
        let version = entry.versionTitle
        self.version.stringValue = [version, entry.contentsTitle].filter { !$0.isEmpty }.joined(separator: " · ")
        self.date.stringValue = DateFormatter.localizedString(from: entry.date, dateStyle: .short, timeStyle: .short)
        self.status.stringValue = entry.status.displayTitle
        self.size.stringValue = ByteCountFormatter.string(fromByteCount: entry.byteCount, countStyle: .file)
        self.version.toolTip = self.version.stringValue
        self.date.toolTip = self.date.stringValue
        self.button.title = entry.canTrash ? localizedString("Move to Trash") : localizedString("Protected package")
        self.button.isEnabled = enabled && entry.canTrash
        self.button.setAccessibilityLabel([self.button.title, version, self.status.stringValue].joined(separator: " · "))
    }
}
