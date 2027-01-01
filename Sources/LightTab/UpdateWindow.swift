import AppKit

/// A modeless window keeps ⌘Tab usable while a request is running.
final class UpdateWindow: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?
    private let updates: UpdateController
    private var state: UpdateController.Presentation = .checking
    private let heading = NSTextField(labelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let stack = NSStackView()
    private let buttons = NSStackView()
    private let spinner = NSProgressIndicator()
    private let width: CGFloat = 420

    init(updates: UpdateController) {
        self.updates = updates
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 468, height: 150),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        #if TESTING
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        #endif
        super.init(window: window)
        window.delegate = self
        heading.font = .systemFont(ofSize: 17, weight: .semibold)
        detail.textColor = .secondaryLabelColor
        detail.font = .systemFont(ofSize: 13)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        let title = NSStackView(views: [spinner, heading])
        title.alignment = .centerY
        buttons.spacing = 8
        stack.orientation = .vertical
        stack.spacing = 14
        stack.alignment = .leading
        [title, detail, buttons].forEach(stack.addArrangedSubview)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = window.contentView!
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            stack.widthAnchor.constraint(equalToConstant: width),
            detail.widthAnchor.constraint(equalToConstant: width),
            buttons.widthAnchor.constraint(equalToConstant: width)
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ presentation: UpdateController.Presentation, activate: Bool = true) {
        state = presentation
        render()
        guard activate, let window else { return }
        if !window.isVisible { window.center() }
        #if !TESTING
        if #available(macOS 14.0, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
        #endif
        window.makeKeyAndOrderFront(nil)
    }

    func render() {
        window?.title = L10n.text("update.title")
        for view in buttons.arrangedSubviews { view.removeFromSuperview() }
        for view in stack.arrangedSubviews where view is NSScrollView { view.removeFromSuperview() }
        spinner.stopAnimation(nil)
        spinner.isHidden = state != .checking
        let space = NSView()
        space.setContentHuggingPriority(.init(1), for: .horizontal)
        buttons.addArrangedSubview(space)
        let version = updates.installed
        switch state {
        case .checking:
            spinner.startAnimation(nil)
            heading.stringValue = L10n.text("update.checking")
            detail.stringValue = L10n.text("update.installed", version)
            addButton("update.cancel", #selector(closeWindow), key: "\u{1b}")
        case .current, .ahead:
            if case .ahead(let latest) = state {
                heading.stringValue = L10n.text("update.ahead")
                detail.stringValue = L10n.text("update.aheadDetail", version, latest)
            } else {
                heading.stringValue = L10n.text("update.current")
                detail.stringValue = L10n.text("update.currentDetail", version)
            }
            addButton("update.releases", #selector(openRelease))
            addButton("update.close", #selector(closeWindow), key: "\r")
        case .failed(let offline):
            heading.stringValue = L10n.text("update.failed")
            detail.stringValue = L10n.text(offline ? "update.offline" : "update.unavailable")
            addButton("update.releases", #selector(openRelease))
            addButton("update.close", #selector(closeWindow), key: "\u{1b}")
            addButton("update.retry", #selector(retry), key: "\r")
        case .available(let release):
            heading.stringValue = L10n.text("update.available", release.version)
            detail.stringValue = L10n.text("update.detail", version)
            showNotes(release.notes(for: Language.current))
            addButton("update.skip", #selector(skip))
            addButton("update.later", #selector(remind), key: "\u{1b}")
            addButton("update.download", #selector(openRelease), key: "\r")
        }
        window?.setContentSize(NSSize(width: width + 48, height: stack.fittingSize.height + 48))
    }

    private func addButton(_ title: String, _ action: Selector, key: String = "") {
        let button = NSButton(title: L10n.text(title), target: self, action: action)
        button.setAccessibilityIdentifier(title)
        button.keyEquivalent = key
        button.bezelStyle = .rounded
        buttons.addArrangedSubview(button)
    }

    private func showNotes(_ text: String) {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        stack.insertArrangedSubview(scroll, at: 2)
        scroll.widthAnchor.constraint(equalToConstant: width).isActive = true
        scroll.heightAnchor.constraint(equalToConstant: 175).isActive = true
        let notes = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 175))
        notes.isEditable = false
        notes.isRichText = false
        notes.font = .systemFont(ofSize: 13)
        notes.textContainerInset = NSSize(width: 8, height: 8)
        notes.autoresizingMask = [.width]
        notes.textContainer?.widthTracksTextView = true
        notes.setAccessibilityLabel(L10n.text("update.notes"))
        notes.string = text.isEmpty ? L10n.text("update.noNotes") : text
        scroll.documentView = notes
        notes.setSelectedRange(NSRange(location: 0, length: 0))
        notes.scrollToBeginningOfDocument(nil)
    }

    @objc private func closeWindow() { close() }
    @objc private func retry() { updates.checkNow() }

    @objc private func skip() {
        if case .available(let release) = state { updates.skip(release) }
        close()
    }

    @objc private func remind() {
        if case .available(let release) = state { updates.remindLater(release) }
        close()
    }

    @objc private func openRelease() {
        let page: URL
        if case .available(let release) = state {
            page = release.page
        } else {
            page = UpdateRelease.latest
        }
        if NSWorkspace.shared.open(page) {
            close()
        } else {
            detail.stringValue = L10n.text("update.openFailed", page.absoluteString)
            window?.setContentSize(NSSize(width: width + 48, height: stack.fittingSize.height + 48))
        }
    }

    func windowWillClose(_ notification: Notification) {
        spinner.stopAnimation(nil)
        updates.cancelManualCheck()
        DispatchQueue.main.async { [weak self] in
            guard self?.window?.isVisible != true else { return }
            self?.onClose?()
            NSApp.giveFocusBack()
        }
    }
}
