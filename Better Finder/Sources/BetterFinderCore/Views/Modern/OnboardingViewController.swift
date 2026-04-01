import AppKit

final class OnboardingViewController: NSViewController {

    private let pages: [OnboardingPage] = [
        OnboardingPage(
            icon: "sparkles",
            title: "Welcome to Better Finder",
            description: "A faster, more powerful replacement for Finder with advanced features."
        ),
        OnboardingPage(
            icon: "square.grid.2x2",
            title: "4 View Modes",
            description: "Switch between List, Grid, Tree, and Column views. Choose what works best for you."
        ),
        OnboardingPage(
            icon: "command",
            title: "Command Palette",
            description: "Press Cmd+Shift+P to open the command palette. Quick access to all features."
        ),
        OnboardingPage(
            icon: "checklist",
            title: "Batch Operations",
            description: "Multi-select files with right-click to perform batch rename, move, copy, and more."
        ),
        OnboardingPage(
            icon: "network",
            title: "Network Shares",
            description: "Discover and connect to network shares with built-in Bonjour discovery."
        ),
        OnboardingPage(
            icon: "tag",
            title: "Tags & Organization",
            description: "Color-coded tags help you organize and find files across your entire system."
        ),
    ]

    private var currentPage = 0

    private lazy var cardView: NSView = {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        view.layer?.cornerRadius = 16
        view.layer?.shadowColor = NSColor.black.cgColor
        view.layer?.shadowOpacity = 0.1
        view.layer?.shadowOffset = CGSize(width: 0, height: 4)
        view.layer?.shadowRadius = 12
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private lazy var iconView: NSImageView = {
        let imageView = NSImageView()
        imageView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 64, weight: .thin)
        imageView.contentTintColor = DesignSystem.Colors.primary
        imageView.translatesAutoresizingMaskIntoConstraints = false
        return imageView
    }()

    private lazy var titleLabel: NSTextField = {
        let label = NSTextField(labelWithString: "")
        label.font = DesignSystem.Typography.display
        label.textColor = DesignSystem.Colors.textPrimary
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private lazy var descriptionLabel: NSTextField = {
        let label = NSTextField(labelWithString: "")
        label.font = DesignSystem.Typography.bodyLarge
        label.textColor = DesignSystem.Colors.textSecondary
        label.alignment = .center
        label.cell?.wraps = true
        label.maximumNumberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private lazy var dotsStack: NSStackView = {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private lazy var previousButton: NSButton = {
        let button = NSButton(title: "Previous", target: self, action: #selector(previousTapped))
        button.bezelStyle = .rounded
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }()

    private lazy var nextButton: NSButton = {
        let button = NSButton(title: "Next", target: self, action: #selector(nextTapped))
        button.bezelStyle = .rounded
        button.keyEquivalent = "\r"
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }()

    private lazy var skipButton: NSButton = {
        let button = NSButton(title: "Skip Tour", target: self, action: #selector(skipTapped))
        button.isBordered = false
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: DesignSystem.Colors.textTertiary
        ]
        button.attributedTitle = NSAttributedString(string: "Skip Tour", attributes: attributes)
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }()

    private lazy var getStartedButton: NSButton = {
        let button = NSButton(title: "Get Started", target: self, action: #selector(getStartedTapped))
        button.bezelStyle = .rounded
        button.keyEquivalent = "\r"
        button.isHidden = true
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }()

    private var onComplete: (() -> Void)?

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        self.view = root

        setupUI()
        updatePage()
    }

    private func setupUI() {
        view.addSubview(cardView)

        let contentStack = NSStackView()
        contentStack.orientation = .vertical
        contentStack.alignment = .centerX
        contentStack.spacing = DesignSystem.Spacing.lg
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(contentStack)

        contentStack.addArrangedSubview(iconView)
        contentStack.addArrangedSubview(titleLabel)
        contentStack.addArrangedSubview(descriptionLabel)

        let buttonsStack = NSStackView(views: [previousButton, nextButton])
        buttonsStack.spacing = DesignSystem.Spacing.md
        buttonsStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(buttonsStack)

        view.addSubview(dotsStack)
        view.addSubview(skipButton)
        view.addSubview(getStartedButton)

        NSLayoutConstraint.activate([
            cardView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            cardView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            cardView.widthAnchor.constraint(equalToConstant: 420),
            cardView.heightAnchor.constraint(greaterThanOrEqualToConstant: 340),

            contentStack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: DesignSystem.Spacing.xl),
            contentStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: DesignSystem.Spacing.xl),
            contentStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -DesignSystem.Spacing.xl),
            contentStack.bottomAnchor.constraint(equalTo: buttonsStack.topAnchor, constant: -DesignSystem.Spacing.xl),

            iconView.widthAnchor.constraint(equalToConstant: 80),
            iconView.heightAnchor.constraint(equalToConstant: 80),

            descriptionLabel.widthAnchor.constraint(equalTo: contentStack.widthAnchor),

            buttonsStack.centerXAnchor.constraint(equalTo: cardView.centerXAnchor),
            buttonsStack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -DesignSystem.Spacing.xl),

            dotsStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            dotsStack.topAnchor.constraint(equalTo: cardView.bottomAnchor, constant: DesignSystem.Spacing.lg),

            skipButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: DesignSystem.Spacing.lg),
            skipButton.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -DesignSystem.Spacing.lg),

            getStartedButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -DesignSystem.Spacing.lg),
            getStartedButton.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -DesignSystem.Spacing.lg),
        ])

        setupDots()
    }

    private func setupDots() {
        dotsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        for i in 0..<pages.count {
            let dot = NSView()
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 4
            dot.layer?.backgroundColor = i == 0 ? DesignSystem.Colors.primary.cgColor : DesignSystem.Colors.textTertiary.cgColor
            dot.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                dot.widthAnchor.constraint(equalToConstant: 8),
                dot.heightAnchor.constraint(equalToConstant: 8),
            ])
            dotsStack.addArrangedSubview(dot)
        }
    }

    private func updatePage() {
        let page = pages[currentPage]
        iconView.image = NSImage(systemSymbolName: page.icon, accessibilityDescription: page.title)
        titleLabel.stringValue = page.title
        descriptionLabel.stringValue = page.description

        previousButton.isEnabled = currentPage > 0
        nextButton.isHidden = currentPage == pages.count - 1
        getStartedButton.isHidden = currentPage != pages.count - 1
        skipButton.isHidden = currentPage == pages.count - 1

        for (index, dot) in dotsStack.arrangedSubviews.enumerated() {
            dot.layer?.backgroundColor = index == currentPage ? DesignSystem.Colors.primary.cgColor : DesignSystem.Colors.textTertiary.cgColor
        }
    }

    func setOnComplete(_ handler: @escaping () -> Void) {
        self.onComplete = handler
    }

    @objc private func previousTapped() {
        guard currentPage > 0 else { return }
        currentPage -= 1
        updatePage()
    }

    @objc private func nextTapped() {
        guard currentPage < pages.count - 1 else { return }
        currentPage += 1
        updatePage()
    }

    @objc private func skipTapped() {
        markOnboardingComplete()
        onComplete?()
    }

    @objc private func getStartedTapped() {
        markOnboardingComplete()
        onComplete?()
    }

    private func markOnboardingComplete() {
        UserDefaults.standard.set(true, forKey: "hasCompletedOnboarding")
    }

    static func shouldShowOnboarding() -> Bool {
        return !UserDefaults.standard.bool(forKey: "hasCompletedOnboarding")
    }
}

struct OnboardingPage {
    let icon: String
    let title: String
    let description: String
}
