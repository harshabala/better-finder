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
    
    required init?(coder: NSCoder) { fatalError() }
    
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
        titleLabel.font = .boldSystemFont(ofSize: 16)
        titleLabel.alignment = .center
        addSubview(titleLabel)
        
        detailLabel.translatesAutoresizingMaskIntoConstraints = false
        detailLabel.font = .systemFont(ofSize: 12)
        detailLabel.textColor = .secondaryLabelColor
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
            qlView.isHidden = true
            qlView.previewItem = nil // Unload QL
            
            playerView.isHidden = false
            
            // Stop previous
            currentPlayer?.pause()
            currentPlayer = nil
            
            let player = AVPlayer(url: item.url)
            player.pause() // ENSURE PAUSED at start
            playerView.player = player
            currentPlayer = player
            
        } else {
            // SHOW QUICK LOOK
            playerView.isHidden = true
            currentPlayer?.pause()
            currentPlayer = nil
            playerView.player = nil
            
            qlView.isHidden = false
            qlView.previewItem = item.url as QLPreviewItem
        }
    }
}
