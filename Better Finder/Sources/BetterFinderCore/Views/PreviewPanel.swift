import AppKit
import Quartz
import AVKit
import UniformTypeIdentifiers

class PreviewPanel: NSView {
    
    private let titleLabel = NSTextField(labelWithString: "No Selection")
    private let detailLabel = NSTextField(labelWithString: "")
    
    private let qlView = QLPreviewView()
    private let playerView = AVPlayerView()
    private let thumbnailView = NSImageView()
    
    private var currentPlayer: AVPlayer?
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }
    
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit {
        currentPlayer?.pause()
        currentPlayer = nil
        playerView.player = nil
    }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        
        // Setup QL
        qlView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(qlView)
        
        // Setup AV (Hidden by default)
        playerView.translatesAutoresizingMaskIntoConstraints = false
        playerView.controlsStyle = .inline
        playerView.isHidden = true
        addSubview(playerView)
        
        // Thumbnail overlay (for instant preview)
        thumbnailView.translatesAutoresizingMaskIntoConstraints = false
        thumbnailView.imageScaling = .scaleProportionallyUpOrDown
        thumbnailView.isHidden = true
        addSubview(thumbnailView)
        
        // Labels
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = DesignSystem.Typography.headingMedium
        titleLabel.alignment = .center
        addSubview(titleLabel)
        
        detailLabel.translatesAutoresizingMaskIntoConstraints = false
        detailLabel.font = DesignSystem.Typography.bodySmall
        detailLabel.textColor = DesignSystem.Colors.textSecondary
        detailLabel.alignment = .center
        addSubview(detailLabel)
        
        NSLayoutConstraint.activate([
            // QL
            qlView.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            qlView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            qlView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            qlView.bottomAnchor.constraint(equalTo: titleLabel.topAnchor, constant: -20),
            
            // AV (Same frame as QL)
            playerView.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            playerView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            playerView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            playerView.bottomAnchor.constraint(equalTo: titleLabel.topAnchor, constant: -20),
            
            // Thumbnail (same frame)
            thumbnailView.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            thumbnailView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            thumbnailView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            thumbnailView.bottomAnchor.constraint(equalTo: titleLabel.topAnchor, constant: -20),
            
            // Labels
            titleLabel.bottomAnchor.constraint(equalTo: detailLabel.topAnchor, constant: -8),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            
            detailLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -20),
            detailLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            detailLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            detailLabel.heightAnchor.constraint(equalToConstant: 16)
        ])
    }
    
    func update(with item: FileMetadata) {
        titleLabel.stringValue = item.name
        detailLabel.stringValue = item.humanSize
        thumbnailView.isHidden = true
        thumbnailView.image = nil
        
        let targetSize = CGSize(
            width: max(200, bounds.width - 40),
            height: max(200, bounds.height - 140)
        )
        if ThumbnailManager.shared.supportsThumbnail(for: item.url) {
            ThumbnailManager.shared.requestThumbnail(for: item.url, size: targetSize) { [weak self] image in
                guard let self, let image else { return }
                self.thumbnailView.image = image
                self.thumbnailView.isHidden = false
            }
        }
        
        let extensionsForAV = ["mp4", "mov", "m4v", "mp3", "wav", "m4a"]
        let ext = item.url.pathExtension.lowercased()
        
        if extensionsForAV.contains(ext) {
            // SHOW AV PLAYER
            // Stop previous
            currentPlayer?.pause()
            currentPlayer = nil

            let player = AVPlayer(url: item.url)
            player.pause() // ENSURE PAUSED at start
            playerView.player = player
            currentPlayer = player

            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                qlView.isHidden = true
                qlView.previewItem = nil
                playerView.isHidden = false
            } else {
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.15
                    qlView.animator().alphaValue = 0
                }, completionHandler: { [weak self] in
                    guard let self else { return }
                    self.qlView.isHidden = true
                    self.qlView.alphaValue = 1
                    self.qlView.previewItem = nil
                    self.playerView.alphaValue = 0
                    self.playerView.isHidden = false
                    NSAnimationContext.runAnimationGroup({ context in
                        context.duration = 0.15
                        self.playerView.animator().alphaValue = 1
                    })
                })
            }

        } else {
            // SHOW QUICK LOOK
            currentPlayer?.pause()
            currentPlayer = nil
            playerView.player = nil

            qlView.previewItem = item.url as QLPreviewItem

            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                playerView.isHidden = true
                qlView.isHidden = false
            } else {
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.15
                    playerView.animator().alphaValue = 0
                }, completionHandler: { [weak self] in
                    guard let self else { return }
                    self.playerView.isHidden = true
                    self.playerView.alphaValue = 1
                    self.qlView.alphaValue = 0
                    self.qlView.isHidden = false
                    NSAnimationContext.runAnimationGroup({ context in
                        context.duration = 0.15
                        self.qlView.animator().alphaValue = 1
                    })
                })
            }
        }
    }
}
