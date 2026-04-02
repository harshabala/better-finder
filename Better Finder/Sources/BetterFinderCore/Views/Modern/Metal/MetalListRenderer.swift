import AppKit
import MetalKit

final class MetalListRenderer: NSObject, MTKViewDelegate {
    struct Vertex {
        var position: SIMD2<Float>
        var texCoord: SIMD2<Float>
        var color: SIMD4<Float>
        var clipRect: SIMD4<Float>
    }

    struct Uniforms {
        var viewportSize: SIMD2<Float>
    }

    var files: [FileMetadata] = []
    var selectedIndices = IndexSet()
    var hoverIndex: Int?
    var marqueeRect: CGRect?
    var scrollOffset: CGFloat = 0
    var viewportSize: CGSize = .zero
    var contentHeight: CGFloat = 0
    var isFlattened: Bool = false
    var baseDirectory: URL?
    var hoverBreadcrumb: String?
    var displayMode: FileListDisplayMode = .list
    var renderOrigin: CGPoint = .zero

    var selectionTriggered: Bool = false

    var onSelectionTriggered: (() -> Void)?
    var onFrame: ((CFTimeInterval) -> Void)?

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let pipelineState: MTLRenderPipelineState?
    private let samplerState: MTLSamplerState
    private let whiteTexture: MTLTexture

    private let nameAtlas: MetalGlyphAtlas
    private let secondaryAtlas: MetalGlyphAtlas
    private let iconAtlas: MetalIconAtlas
    private let thumbnailAtlas: MetalThumbnailAtlas
    private let thumbnailSize = CGSize(width: 24, height: 24)
    private let gridThumbnailSize = CGSize(width: 96, height: 96)

    private let thumbnailQueue = DispatchQueue(label: "BetterFinder.MetalThumbs")
    private var pendingThumbnails: [(String, NSImage, CGSize)] = []
    private var thumbnailInfos: [String: MetalThumbnailAtlas.ThumbnailInfo] = [:]
    private var requestedThumbnails: Set<String> = []

    private var vertexBuffer: MTLBuffer
    private var uniformBuffer: MTLBuffer
    private var vertices: [Vertex] = []
    private var lastFrameTime: CFTimeInterval = CACurrentMediaTime()
    private var accumulator: CFTimeInterval = 0
    private var hoverSprings: [Int: Spring] = [:]
    private var selectionSprings: [Int: Spring] = [:]
    private var pulseStartTimes: [Int: CFTimeInterval] = [:]
    private var breadcrumbAlpha: Float = 0
    private var lastBreadcrumb: String?
    private var frameDelta: CFTimeInterval = 1.0 / 60.0
    private var lastPrefetchAnchor: Int = -1
    private var lastPrefetchTime: CFTimeInterval = 0
    private var directoryEntryStartTime: CFTimeInterval = 0
    private var isEnteringDirectory: Bool = false
    private var lastTelemetrySampleTime: CFTimeInterval = 0


    private struct BatchCounts {
        var background: Int = 0
        var thumbnails: Int = 0
        var icons: Int = 0
        var text: Int = 0
        var secondaryText: Int = 0
    }

    private var batchCounts = BatchCounts()

    // MARK: - Frame Metrics
    struct FrameMetrics {
        var lastFrameDuration: TimeInterval = 0
        var droppedFrameCount: Int = 0
        var totalFrameCount: Int = 0
        var recentFrameTimes: [TimeInterval] = []
        private let maxRecent = 60
        
        mutating func recordFrame(duration: TimeInterval) {
            lastFrameDuration = duration
            totalFrameCount += 1
            if duration > 0.016 { // > 16ms (below 60fps)
                droppedFrameCount += 1
            }
            recentFrameTimes.append(duration)
            if recentFrameTimes.count > maxRecent {
                recentFrameTimes.removeFirst()
            }
        }
        
        var averageFrameTime: TimeInterval {
            guard !recentFrameTimes.isEmpty else { return 0 }
            return recentFrameTimes.reduce(0, +) / Double(recentFrameTimes.count)
        }
        
        var currentFPS: Double {
            guard averageFrameTime > 0 else { return 0 }
            return 1.0 / averageFrameTime
        }
    }
    
    private(set) var frameMetrics = FrameMetrics()

    func triggerPulse(for row: Int) {
        pulseStartTimes[row] = CACurrentMediaTime()
    }

    func resetThumbnailCache() {
        requestedThumbnails.removeAll()
        thumbnailInfos.removeAll()
        thumbnailAtlas.reset()
        directoryEntryStartTime = CACurrentMediaTime()
        isEnteringDirectory = true
    }



    init(device: MTLDevice) {
        self.device = device
        self.commandQueue = device.makeCommandQueue()!
        self.pipelineState = Self.makePipeline(device: device)
        if self.pipelineState == nil {
            AppLogger.shared.warning(
                "Metal pipeline unavailable; rendering disabled",
                category: .ui
            )
        } else {
            AppLogger.shared.info("Metal pipeline created successfully", category: .ui)
        }
        self.samplerState = Self.makeSampler(device: device)

        let whiteDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        whiteDesc.usage = [.shaderRead]
        whiteDesc.storageMode = .shared
        self.whiteTexture = device.makeTexture(descriptor: whiteDesc)!
        var whitePixel: UInt32 = 0xFFFFFFFF
        whiteTexture.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &whitePixel, bytesPerRow: 4)

        self.nameAtlas = MetalGlyphAtlas(device: device, font: DesignSystem.Typography.bodyMedium)
        self.secondaryAtlas = MetalGlyphAtlas(device: device, font: DesignSystem.Typography.bodySmall)
        self.iconAtlas = MetalIconAtlas(device: device)
        self.thumbnailAtlas = MetalThumbnailAtlas(device: device)

        self.vertexBuffer = device.makeBuffer(length: MemoryLayout<Vertex>.stride * 80000, options: [])!
        self.uniformBuffer = device.makeBuffer(length: MemoryLayout<Uniforms>.stride, options: [])!
        super.init()
        vertices.reserveCapacity(60000)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        viewportSize = view.bounds.size
    }

    func draw(in view: MTKView) {
        let frameStart = CACurrentMediaTime()
        
        guard let drawable = view.currentDrawable,
              let descriptor = view.currentRenderPassDescriptor else { return }

        let now = CACurrentMediaTime()
        let delta = now - lastFrameTime
        lastFrameTime = now
        prepareFrame(delta: delta)

        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else { return }

        encodePrepared(in: encoder)

        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()

        if selectionTriggered {
            selectionTriggered = false
            onSelectionTriggered?()
        }
        
        // Record frame metrics
        let frameDuration = CACurrentMediaTime() - frameStart
        frameMetrics.recordFrame(duration: frameDuration)
        emitFrameTelemetrySampleIfNeeded(at: frameStart)
        
        // Log stalls in debug builds
        #if DEBUG
        if frameDuration > 0.016 {
            AppLogger.shared.debug(
                "Metal frame exceeded 16ms budget",
                category: .ui,
                metadata: ["duration_ms": String(format: "%.2f", frameDuration * 1000)]
            )
        }
        #endif
    }

    private func emitFrameTelemetrySampleIfNeeded(at timestamp: CFTimeInterval) {
        guard PerformanceTelemetry.shared.isEnabled else { return }
        guard frameMetrics.totalFrameCount >= 30 else { return }
        guard timestamp - lastTelemetrySampleTime >= 2.0 else { return }

        lastTelemetrySampleTime = timestamp
        let dropRate: Double
        if frameMetrics.totalFrameCount > 0 {
            dropRate = Double(frameMetrics.droppedFrameCount) / Double(frameMetrics.totalFrameCount)
        } else {
            dropRate = 0
        }

        let displayModeName: String
        switch displayMode {
        case .list:
            displayModeName = "list"
        case .grid:
            displayModeName = "grid"
        case .columns:
            displayModeName = "columns"
        case .tree:
            displayModeName = "tree"
        }

        PerformanceTelemetry.shared.recordEvent(
            "ui.frame.sample",
            durationMs: frameMetrics.averageFrameTime * 1000,
            context: [
                "fps": String(format: "%.2f", frameMetrics.currentFPS),
                "drop_rate": String(format: "%.4f", dropRate),
                "dropped_frames": "\(frameMetrics.droppedFrameCount)",
                "total_frames": "\(frameMetrics.totalFrameCount)",
                "display_mode": displayModeName,
                "flattened": isFlattened ? "true" : "false",
                "file_count": "\(files.count)"
            ]
        )
    }

    func prepareFrame(delta: CFTimeInterval) {
        frameDelta = delta
        accumulator += delta
        let fixedStep = 1.0 / 60.0
        if accumulator >= fixedStep {
            accumulator -= fixedStep
        }
        onFrame?(delta)
        buildVertices()
        updateUniforms()
    }

    func encodePrepared(in encoder: MTLRenderCommandEncoder) {
        guard let pipelineState = pipelineState else { return }
        encoder.setRenderPipelineState(pipelineState)
        encoder.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
        encoder.setVertexBuffer(uniformBuffer, offset: 0, index: 1)
        encoder.setFragmentSamplerState(samplerState, index: 0)

        let totalVertices = vertices.count
        var cursor = 0

        if totalVertices > 0 {
            let bgCount = batchCounts.background
            if bgCount > 0 {
                encoder.setFragmentTexture(whiteTexture, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: cursor, vertexCount: bgCount)
                cursor += bgCount
            }
            let thumbCount = batchCounts.thumbnails
            if thumbCount > 0 {
                encoder.setFragmentTexture(thumbnailAtlas.texture, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: cursor, vertexCount: thumbCount)
                cursor += thumbCount
            }
            let iconCount = batchCounts.icons
            if iconCount > 0 {
                encoder.setFragmentTexture(iconAtlas.texture, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: cursor, vertexCount: iconCount)
                cursor += iconCount
            }
            let textCount = batchCounts.text
            if textCount > 0 {
                encoder.setFragmentTexture(nameAtlas.texture, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: cursor, vertexCount: textCount)
                cursor += textCount
            }
            let secondaryCount = batchCounts.secondaryText
            if secondaryCount > 0 {
                encoder.setFragmentTexture(secondaryAtlas.texture, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: cursor, vertexCount: secondaryCount)
            }
        }
    }

    private func updateUniforms() {
        let uniforms = Uniforms(viewportSize: SIMD2<Float>(Float(viewportSize.width), Float(viewportSize.height)))
        uniformBuffer.contents().copyMemory(from: [uniforms], byteCount: MemoryLayout<Uniforms>.stride)
    }

    private func buildVertices() {
        vertices.removeAll(keepingCapacity: true)
        var backgroundVertices: [Vertex] = []
        var thumbnailVertices: [Vertex] = []
        var iconVertices: [Vertex] = []
        var textVertices: [Vertex] = []
        var secondaryVertices: [Vertex] = []

        processPendingThumbnails()

        let visibleWidth = viewportSize.width
        let visibleHeight = viewportSize.height
        guard visibleWidth > 0, visibleHeight > 0 else { return }

        let viewportClip = CGRect(x: 0, y: 0, width: visibleWidth, height: visibleHeight)
        let backgroundColor = DesignSystem.Colors.background.toFloat4()
        appendQuad(
            rect: CGRect(x: 0, y: 0, width: visibleWidth, height: visibleHeight),
            texRect: CGRect(x: 0, y: 0, width: 1, height: 1),
            color: backgroundColor,
            clipRect: viewportClip,
            to: &backgroundVertices
        )

        let selectionColor = DesignSystem.Colors.selection.toFloat4()
        let hoverColor = DesignSystem.Colors.surfaceHover.toFloat4()
        let textPrimary = DesignSystem.Colors.textPrimary.toFloat4()
        let textSecondary = DesignSystem.Colors.textSecondary.toFloat4()
        let textTertiary = DesignSystem.Colors.textTertiary.toFloat4()

        var visibleMinIndex = 0
        var visibleMaxIndex = max(0, files.count - 1)

        if displayMode == .grid {
            let grid = gridLayout(for: visibleWidth)
            let rowStride = grid.itemSize.height + grid.spacing
            let visibleStartRow = max(0, Int((scrollOffset - grid.inset) / rowStride))
            let visibleEndRow = max(visibleStartRow, Int((scrollOffset + visibleHeight - grid.inset) / rowStride) + 1)
            let overscanRows = 2
            let startRow = max(0, visibleStartRow - overscanRows)
            let endRow = max(startRow, visibleEndRow + overscanRows)
            let startIndex = startRow * grid.columns
            let endIndex = min(files.count - 1, (endRow + 1) * grid.columns - 1)
            if files.isEmpty || endIndex < startIndex { return }
            visibleMinIndex = startIndex
            visibleMaxIndex = endIndex

            for index in startIndex...endIndex {
                let file = files[index]
                let row = index / grid.columns
                let col = index % grid.columns
                let x = grid.inset + CGFloat(col) * (grid.itemSize.width + grid.spacing)
                let y = grid.inset + CGFloat(row) * (grid.itemSize.height + grid.spacing) - scrollOffset
                let itemRect = CGRect(x: x, y: y, width: grid.itemSize.width, height: grid.itemSize.height)
                let itemClip = itemRect
                let hoverAlpha = hoverAlpha(for: index)
                let selectionAlpha = selectionAlpha(for: index)
                let pulseAlpha = pulse(for: index)

                if selectionAlpha > 0.01 {
                    let animatedSelection = SIMD4<Float>(selectionColor.x, selectionColor.y, selectionColor.z, selectionColor.w * selectionAlpha)
                    appendRoundedRect(itemRect.insetBy(dx: 4, dy: 4), radius: 10, color: animatedSelection, clipRect: itemClip, to: &backgroundVertices)
                } else if hoverIndex == index {
                    let animatedHover = SIMD4<Float>(hoverColor.x, hoverColor.y, hoverColor.z, hoverColor.w * hoverAlpha)
                    appendRoundedRect(itemRect.insetBy(dx: 4, dy: 4), radius: 10, color: animatedHover, clipRect: itemClip, to: &backgroundVertices)
                }

                if pulseAlpha > 0.01 {
                    let pulseColor = SIMD4<Float>(selectionColor.x, selectionColor.y, selectionColor.z, 0.35 * pulseAlpha)
                    let pulseRect = itemRect.insetBy(dx: 2, dy: 2).insetBy(dx: -2 * CGFloat(pulseAlpha), dy: -2 * CGFloat(pulseAlpha))
                    appendRoundedRect(pulseRect, radius: 12, color: pulseColor, clipRect: itemClip, to: &backgroundVertices)
                }

                let thumbRect = CGRect(
                    x: itemRect.midX - gridThumbnailSize.width / 2,
                    y: itemRect.minY + 12,
                    width: gridThumbnailSize.width,
                    height: gridThumbnailSize.height
                )
                if let thumbInfo = thumbnailInfo(for: file, size: gridThumbnailSize) {
                    appendQuad(rect: thumbRect, texRect: thumbInfo.texRect, color: SIMD4<Float>(1, 1, 1, 1), clipRect: itemClip, to: &thumbnailVertices)
                } else {
                    let iconStyle: IconSystem.IconStyle = file.isDirectory ? .colored : .monotone
                    var icon = IconSystem.icon(for: file, style: iconStyle)
                    if iconStyle == .monotone {
                        let config = NSImage.SymbolConfiguration(pointSize: DesignSystem.Layout.iconSizeMedium, weight: .regular)
                        icon = icon.withSymbolConfiguration(config) ?? icon
                        icon = icon.tinted(with: DesignSystem.Colors.textSecondary)
                    }
                    let iconKey = iconCacheKey(for: file, style: iconStyle)
                    let iconInfo = iconAtlas.iconInfo(for: iconKey, image: icon, size: gridThumbnailSize)
                    appendQuad(rect: thumbRect, texRect: iconInfo.texRect, color: SIMD4<Float>(1, 1, 1, 1), clipRect: itemClip, to: &iconVertices)
                }

                let nameRect = CGRect(x: itemRect.minX + 6, y: itemRect.maxY - 30, width: itemRect.width - 12, height: 20)
                _ = appendText(file.name, in: nameRect, clipRect: itemRect, color: textPrimary, atlas: nameAtlas, to: &textVertices)
            }
            prefetchThumbnailsAround(visibleMin: visibleMinIndex, visibleMax: visibleMaxIndex, prefetchSize: gridThumbnailSize, aheadCount: grid.columns * 6)
        } else {
            let rowHeight = DesignSystem.Layout.rowHeight
            guard rowHeight > 0 else { return }
            let visibleStartRow = max(0, Int(scrollOffset / rowHeight))
            let visibleEndRow = min(files.count - 1, Int((scrollOffset + visibleHeight) / rowHeight))
            let overscanRows = 12
            let startRow = max(0, visibleStartRow - overscanRows)
            let endRow = min(files.count - 1, visibleEndRow + overscanRows)
            if files.isEmpty || endRow < startRow { return }
            visibleMinIndex = startRow
            visibleMaxIndex = endRow

            let metrics = FileListLayoutMetrics(
                bounds: CGRect(x: 0, y: 0, width: visibleWidth, height: rowHeight),
                showsPath: isFlattened,
                includeActions: false
            )

            for row in startRow...endRow {
                let file = files[row]
                var y = CGFloat(row) * rowHeight - scrollOffset
                let rowRect = CGRect(x: 0, y: y, width: visibleWidth, height: rowHeight)
                let rowClip = rowRect
                
                // Entry animation
                var entryAlpha: Float = 1.0
                if isEnteringDirectory {
                    let elapsed = CACurrentMediaTime() - directoryEntryStartTime
                    let stagger: Double = 0.03
                    let delay = Double(row - visibleStartRow) * stagger
                    let duration: Double = 0.4
                    
                    let progress = max(0, min(1.0, (elapsed - delay) / duration))
                    if progress < 1.0 {
                        let eased = Float(1.0 - pow(1.0 - progress, 3.0)) // cubic ease out
                        entryAlpha = eased
                        y += CGFloat((1.0 - eased) * 15.0) // Slide up from 15px down
                    } else if row == endRow && elapsed > (Double(endRow - visibleStartRow) * stagger + duration) {
                        // All visible items have completed their animation
                        isEnteringDirectory = false
                    }
                }

                let hoverAlpha = hoverAlpha(for: row)
                let selectionAlpha = selectionAlpha(for: row)
                let pulseAlpha = pulse(for: row)
                
                let renderColor: (SIMD4<Float>) -> SIMD4<Float> = { color in
                    return SIMD4<Float>(color.x, color.y, color.z, color.w * entryAlpha)
                }

                if selectionAlpha > 0.01 {
                    let animatedSelection = renderColor(SIMD4<Float>(selectionColor.x, selectionColor.y, selectionColor.z, selectionColor.w * selectionAlpha))
                    appendRoundedRect(CGRect(x: 6, y: y + 2, width: visibleWidth - 12, height: rowHeight - 4), radius: 6, color: animatedSelection, clipRect: rowClip, to: &backgroundVertices)
                } else if hoverIndex == row {
                    let animatedHover = renderColor(SIMD4<Float>(hoverColor.x, hoverColor.y, hoverColor.z, hoverColor.w * hoverAlpha))
                    appendRoundedRect(CGRect(x: 6, y: y + 2, width: visibleWidth - 12, height: rowHeight - 4), radius: 6, color: animatedHover, clipRect: rowClip, to: &backgroundVertices)
                }

                let iconHighlightAlpha = max(selectionAlpha * 0.5, hoverAlpha * 0.35)
                if iconHighlightAlpha > 0.01 {
                    let iconHighlightColor = renderColor(SIMD4<Float>(selectionColor.x, selectionColor.y, selectionColor.z, iconHighlightAlpha))
                    let highlightRect = metrics.iconFrame.insetBy(dx: -4, dy: -3).offsetBy(dx: 0, dy: y)
                    appendRoundedRect(highlightRect, radius: 6, color: iconHighlightColor, clipRect: rowClip, to: &backgroundVertices)
                }

                if pulseAlpha > 0.01 {
                    let pulseColor = renderColor(SIMD4<Float>(selectionColor.x, selectionColor.y, selectionColor.z, 0.35 * pulseAlpha))
                    let pulseRect = rowRect.insetBy(dx: 4, dy: 1).insetBy(dx: -2 * CGFloat(pulseAlpha), dy: -1 * CGFloat(pulseAlpha))
                    appendRoundedRect(pulseRect, radius: 8, color: pulseColor, clipRect: rowClip, to: &backgroundVertices)
                }

                let iconRect = metrics.iconFrame.offsetBy(dx: 0, dy: y)
                if let thumbInfo = thumbnailInfo(for: file, size: thumbnailSize) {
                    appendQuad(rect: iconRect, texRect: thumbInfo.texRect, color: SIMD4<Float>(1, 1, 1, entryAlpha), clipRect: rowClip, to: &thumbnailVertices)
                } else {
                    let iconStyle: IconSystem.IconStyle = file.isDirectory ? .colored : .monotone
                    var icon = IconSystem.icon(for: file, style: iconStyle)
                    if iconStyle == .monotone {
                        let config = NSImage.SymbolConfiguration(pointSize: DesignSystem.Layout.iconSizeMedium, weight: .regular)
                        icon = icon.withSymbolConfiguration(config) ?? icon
                        icon = icon.tinted(with: DesignSystem.Colors.textSecondary)
                    }

                    let iconKey = iconCacheKey(for: file, style: iconStyle)
                    let iconInfo = iconAtlas.iconInfo(for: iconKey, image: icon, size: metrics.iconFrame.size)
                    appendQuad(rect: iconRect, texRect: iconInfo.texRect, color: SIMD4<Float>(1, 1, 1, entryAlpha), clipRect: rowClip, to: &iconVertices)
                }

                let nameRect = metrics.nameFrame.offsetBy(dx: 0, dy: y)
                let nameClip = CGRect(x: nameRect.minX, y: rowRect.minY, width: nameRect.width, height: rowRect.height)
                _ = appendText(file.name, in: nameRect, clipRect: nameClip, color: renderColor(textPrimary), atlas: nameAtlas, to: &textVertices)

                let dateRect = metrics.dateFrame.offsetBy(dx: 0, dy: y)
                let dateClip = CGRect(x: dateRect.minX, y: rowRect.minY, width: dateRect.width, height: rowRect.height)
                _ = appendText(file.relativeDateString, in: dateRect, clipRect: dateClip, color: renderColor(textTertiary), atlas: secondaryAtlas, to: &secondaryVertices)

                let sizeRect = metrics.sizeFrame.offsetBy(dx: 0, dy: y)
                let sizeText = file.isDirectory ? "--" : file.humanSize
                let sizeClip = CGRect(x: sizeRect.minX, y: rowRect.minY, width: sizeRect.width, height: rowRect.height)
                _ = appendText(sizeText, in: sizeRect, clipRect: sizeClip, color: renderColor(textSecondary), atlas: secondaryAtlas, to: &secondaryVertices)

                if isFlattened {
                    let pathRect = metrics.pathFrame.offsetBy(dx: 0, dy: y)
                    let parent = file.url.deletingLastPathComponent().path
                    let base = baseDirectory?.path ?? ""
                    var relative = parent
                    if !base.isEmpty, parent.hasPrefix(base) {
                        relative = String(parent.dropFirst(base.count))
                        if relative.hasPrefix("/") { relative.removeFirst() }
                    }
                    let pathText = relative.isEmpty ? "—" : relative
                    let pathClip = CGRect(x: pathRect.minX, y: rowRect.minY, width: pathRect.width, height: rowRect.height)
                    _ = appendText(pathText, in: pathRect, clipRect: pathClip, color: renderColor(textTertiary), atlas: secondaryAtlas, to: &secondaryVertices)
                }
            }

            prefetchThumbnailsAround(visibleMin: visibleMinIndex, visibleMax: visibleMaxIndex, prefetchSize: thumbnailSize, aheadCount: 80)
        }

        // Drop hover entries for rows outside the viewport to keep map bounded.
        if !hoverSprings.isEmpty {
            for key in hoverSprings.keys where key < visibleMinIndex - 10 || key > visibleMaxIndex + 10 {
                hoverSprings.removeValue(forKey: key)
            }
        }
        if !selectionSprings.isEmpty {
            for key in selectionSprings.keys where key < visibleMinIndex - 10 || key > visibleMaxIndex + 10 {
                selectionSprings.removeValue(forKey: key)
            }
        }

        if let marquee = marqueeRect {
            let marqueeColor = SIMD4<Float>(selectionColor.x, selectionColor.y, selectionColor.z, 0.18)
            appendQuad(rect: marquee, texRect: CGRect(x: 0, y: 0, width: 1, height: 1), color: marqueeColor, clipRect: viewportClip, to: &backgroundVertices)
            let borderColor = SIMD4<Float>(selectionColor.x, selectionColor.y, selectionColor.z, 0.5)
            appendMarqueeBorder(marquee, color: borderColor, clipRect: viewportClip, to: &backgroundVertices)
        }

        if let crumb = hoverBreadcrumb, !crumb.isEmpty {
            lastBreadcrumb = crumb
            breadcrumbAlpha = approach(current: breadcrumbAlpha, target: 1.0, speed: 10.0)
        } else {
            breadcrumbAlpha = approach(current: breadcrumbAlpha, target: 0.0, speed: 8.0)
        }

        if let crumb = lastBreadcrumb, breadcrumbAlpha > 0.01 {
            appendBreadcrumb(crumb, alpha: breadcrumbAlpha, viewportClip: viewportClip, toBackground: &backgroundVertices, toText: &secondaryVertices)
        }

        if contentHeight > viewportClip.height + 1 {
            appendScrollbar(viewport: viewportClip, to: &backgroundVertices)
        }

        vertices.append(contentsOf: backgroundVertices)
        let backgroundCount = backgroundVertices.count
        vertices.append(contentsOf: thumbnailVertices)
        let thumbnailCount = thumbnailVertices.count
        vertices.append(contentsOf: iconVertices)
        let iconCount = iconVertices.count
        vertices.append(contentsOf: textVertices)
        let textCount = textVertices.count
        vertices.append(contentsOf: secondaryVertices)
        let secondaryCount = secondaryVertices.count

        batchCounts = BatchCounts(
            background: backgroundCount,
            thumbnails: thumbnailCount,
            icons: iconCount,
            text: textCount,
            secondaryText: secondaryCount
        )

        if !vertices.isEmpty {
            let count = min(vertices.count, vertexBuffer.length / MemoryLayout<Vertex>.stride)
            vertexBuffer.contents().copyMemory(from: vertices, byteCount: count * MemoryLayout<Vertex>.stride)
        }
    }

    private func appendText(_ text: String, in rect: CGRect, clipRect: CGRect, color: SIMD4<Float>, atlas: MetalGlyphAtlas, to vertices: inout [Vertex]) -> Int {
        guard !text.isEmpty else { return 0 }

        let glyphs = atlas.glyphs(for: text)
        let ellipsisGlyphs = atlas.getEllipsisGlyphs()
        let ellipsisWidth = atlas.getEllipsisWidth()
        let needsEllipsis = atlas.measureWidth(text) > rect.width
        let lineHeight = atlas.lineHeight
        let baseline = rect.minY + (rect.height - lineHeight) / 2 + atlas.ascent
        var x = rect.minX
        var count = 0

        for glyph in glyphs {
            let info = atlas.glyphInfo(for: glyph)
            let bbox = info.bbox
            let glyphX = x + bbox.origin.x
            let glyphY = baseline - bbox.maxY
            let glyphRect = CGRect(x: glyphX, y: glyphY, width: bbox.width, height: bbox.height)

            if bbox.isEmpty {
                x += info.advance
                continue
            }
            if glyphRect.maxX < rect.minX {
                x += info.advance
                continue
            }
            if needsEllipsis && glyphRect.maxX + ellipsisWidth > rect.maxX {
                // draw ellipsis and bail
                for eg in ellipsisGlyphs {
                    let eInfo = atlas.glyphInfo(for: eg)
                    let eBBox = eInfo.bbox
                    if eBBox.isEmpty {
                        x += eInfo.advance
                        continue
                    }
                    let eX = x + eBBox.origin.x
                    let eY = baseline - eBBox.maxY
                    let eRect = CGRect(x: eX, y: eY, width: eBBox.width, height: eBBox.height)
                    appendQuad(rect: eRect, texRect: eInfo.texRect, color: color, clipRect: clipRect, to: &vertices)
                    count += 6
                    x += eInfo.advance
                }
                break
            }

            appendQuad(rect: glyphRect, texRect: info.texRect, color: color, clipRect: clipRect, to: &vertices)
            count += 6
            x += info.advance
        }
        return count
    }

    private func appendQuad(rect: CGRect, texRect: CGRect, color: SIMD4<Float>, clipRect: CGRect, to vertices: inout [Vertex]) {
        let x = Float(rect.minX + renderOrigin.x)
        let y = Float(rect.minY + renderOrigin.y)
        let w = Float(rect.width)
        let h = Float(rect.height)

        let u0 = Float(texRect.minX)
        let v0 = Float(texRect.minY)
        let u1 = Float(texRect.maxX)
        let v1 = Float(texRect.maxY)

        let clip = SIMD4<Float>(
            Float(clipRect.minX + renderOrigin.x),
            Float(clipRect.minY + renderOrigin.y),
            Float(clipRect.width),
            Float(clipRect.height)
        )

        vertices.append(Vertex(position: [x, y], texCoord: [u0, v0], color: color, clipRect: clip))
        vertices.append(Vertex(position: [x + w, y], texCoord: [u1, v0], color: color, clipRect: clip))
        vertices.append(Vertex(position: [x, y + h], texCoord: [u0, v1], color: color, clipRect: clip))

        vertices.append(Vertex(position: [x + w, y], texCoord: [u1, v0], color: color, clipRect: clip))
        vertices.append(Vertex(position: [x + w, y + h], texCoord: [u1, v1], color: color, clipRect: clip))
        vertices.append(Vertex(position: [x, y + h], texCoord: [u0, v1], color: color, clipRect: clip))
    }

    private func appendRoundedRect(_ rect: CGRect, radius: CGFloat, color: SIMD4<Float>, clipRect: CGRect, to vertices: inout [Vertex]) {
        appendQuad(rect: rect, texRect: CGRect(x: 0, y: 0, width: 1, height: 1), color: color, clipRect: clipRect, to: &vertices)
    }

    private func hoverAlpha(for row: Int) -> Float {
        let target: Float = (hoverIndex == row) ? 1.0 : 0.0
        var spring = hoverSprings[row] ?? Spring(value: 0, target: target, config: .snappy)
        spring.target = target
        spring.update(delta: Float(frameDelta))
        hoverSprings[row] = spring
        return spring.value
    }

    private func selectionAlpha(for row: Int) -> Float {
        let isSelected = selectedIndices.contains(row)
        let target: Float = isSelected ? 1.0 : 0.0
        
        // Use a slightly gentler spring for selection to feel more "weighty"
        var spring = selectionSprings[row] ?? Spring(value: target, target: target, config: .gentle)
        spring.target = target
        spring.update(delta: Float(frameDelta))
        selectionSprings[row] = spring
        return spring.value
    }

    private func pulse(for row: Int) -> Float {
        guard let start = pulseStartTimes[row] else { return 0 }
        let elapsed = CACurrentMediaTime() - start
        let duration: CFTimeInterval = 0.35
        if elapsed >= duration {
            pulseStartTimes.removeValue(forKey: row)
            return 0
        }
        let t = Float(elapsed / duration)
        let eased = pow(1.0 - t, 2.0)
        return eased
    }
    
    // Missing helper functions
    
    private func iconCacheKey(for file: FileMetadata, style: IconSystem.IconStyle) -> String {
        return "\(file.url.path)_\(style == .colored ? "c" : "m")"
    }

    private func thumbnailInfo(for file: FileMetadata, size: CGSize) -> MetalThumbnailAtlas.ThumbnailInfo? {
        let key = file.url.path
        if let info = thumbnailInfos[key] {
            return info
        }
        
        if !requestedThumbnails.contains(key) {
            requestedThumbnails.insert(key)
            // Request thumbnail generation...
             ThumbnailManager.shared.requestThumbnail(for: file.url, size: size) { [weak self] image in
                guard let self = self, let img = image else { return }
                self.thumbnailQueue.async {
                    self.pendingThumbnails.append((key, img, size))
                }
            }
        }
        return nil
    }

    private func processPendingThumbnails() {
        var items: [(String, NSImage, CGSize)] = []
        thumbnailQueue.sync {
            items = pendingThumbnails
            pendingThumbnails.removeAll()
        }
        
        for (key, image, size) in items {
            if let info = Optional(thumbnailAtlas.thumbnailInfo(for: key, image: image, size: size)) {
                thumbnailInfos[key] = info
            }
        }
    }

    // Prefetching logic...
    private func prefetchThumbnailsAround(visibleMin: Int, visibleMax: Int, prefetchSize: CGSize, aheadCount: Int) {
        let now = CACurrentMediaTime()
        if now - lastPrefetchTime < 0.1 { return }
        lastPrefetchTime = now
        
        let center = (visibleMin + visibleMax) / 2
        if abs(center - lastPrefetchAnchor) < 10 { return }
        lastPrefetchAnchor = center
        
        // Simple prefetch logic
        let start = max(0, visibleMin - aheadCount)
        let end = min(files.count - 1, visibleMax + aheadCount)
        
        for i in start...end {
            if i >= visibleMin && i <= visibleMax { continue } // Skip visible
            let file = files[i]
            _ = thumbnailInfo(for: file, size: prefetchSize)
        }
    }

    private func appendMarqueeBorder(_ rect: CGRect, color: SIMD4<Float>, clipRect: CGRect, to vertices: inout [Vertex]) {
        let t = CGFloat(1)
        let top = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: t)
        let bottom = CGRect(x: rect.minX, y: rect.maxY - t, width: rect.width, height: t)
        let left = CGRect(x: rect.minX, y: rect.minY, width: t, height: rect.height)
        let right = CGRect(x: rect.maxX - t, y: rect.minY, width: t, height: rect.height)
        
        appendQuad(rect: top, texRect: .zero, color: color, clipRect: clipRect, to: &vertices)
        appendQuad(rect: bottom, texRect: .zero, color: color, clipRect: clipRect, to: &vertices)
        appendQuad(rect: left, texRect: .zero, color: color, clipRect: clipRect, to: &vertices)
        appendQuad(rect: right, texRect: .zero, color: color, clipRect: clipRect, to: &vertices)
    }

    private func approach(current: Float, target: Float, speed: Float) -> Float {
        let dt = Float(frameDelta)
        let diff = target - current
        if abs(diff) < 0.001 { return target }
        return current + diff * min(1.0, dt * speed)
    }

    private func appendBreadcrumb(_ text: String, alpha: Float, viewportClip: CGRect, toBackground: inout [Vertex], toText: inout [Vertex]) {
        let padding: CGFloat = 8
        let height: CGFloat = 26
        let width = nameAtlas.measureWidth(text) + padding * 2
        
        // Center top
        let x = (viewportSize.width - width) / 2
        let y: CGFloat = 40
        let rect = CGRect(x: x, y: y, width: width, height: height)
        
        let bg = SIMD4<Float>(0.2, 0.2, 0.2, 0.9 * alpha)
        appendRoundedRect(rect, radius: 13, color: bg, clipRect: viewportClip, to: &toBackground)
        
        let textRect = CGRect(x: x + padding, y: y + 4, width: width - padding * 2, height: height - 8)
        let textColor = SIMD4<Float>(1, 1, 1, alpha)
        _ = appendText(text, in: textRect, clipRect: viewportClip, color: textColor, atlas: nameAtlas, to: &toText)
    }

    private func appendScrollbar(viewport: CGRect, to vertices: inout [Vertex]) {
        let trackHeight = viewport.height
        let thumbHeight = max(30, trackHeight * (viewport.height / contentHeight))
        let progress = scrollOffset / (contentHeight - viewport.height)
        let travel = trackHeight - thumbHeight - 8 // 4px padding top/bottom
        let y = 4 + travel * progress
        
        let rect = CGRect(x: viewport.width - 10, y: y, width: 6, height: thumbHeight)
        let color = SIMD4<Float>(0.5, 0.5, 0.5, 0.5)
        appendRoundedRect(rect, radius: 3, color: color, clipRect: viewport, to: &vertices)
    }
    
    private func gridLayout(for width: CGFloat) -> MetalListInteraction.GridLayout {
        let itemWidth: CGFloat = 140
        let itemHeight: CGFloat = 168
        let spacing: CGFloat = 16
        let available = width - spacing // at least one spacing
        let columns = max(1, Int(available / (itemWidth + spacing)))
        
        // Center the grid
        let totalWidth = CGFloat(columns) * itemWidth + CGFloat(columns - 1) * spacing
        let inset = max(spacing, (width - totalWidth) / 2)
        
        return MetalListInteraction.GridLayout(
            columns: columns,
            itemSize: CGSize(width: itemWidth, height: itemHeight),
            spacing: spacing,
            inset: inset
        )
    }
    
    // Helper to get static shader methods
    static func makePipeline(device: MTLDevice) -> MTLRenderPipelineState? {
        // Try SPM resource bundle first, then main bundle, then default library
        let library: MTLLibrary? = {
            let bundleName = "BetterFinder_BetterFinderCore"
            let candidates = [
                Bundle.main.resourceURL,
                Bundle.main.bundleURL
            ]
            for candidate in candidates {
                if let bundleURL = candidate?.appendingPathComponent(bundleName + ".bundle"),
                   let resourceBundle = Bundle(url: bundleURL) {
                    do {
                        return try device.makeDefaultLibrary(bundle: resourceBundle)
                    } catch {
                        AppLogger.shared.debug(
                            "Failed to load Metal shader library from candidate bundle",
                            category: .ui,
                            metadata: [
                                "bundle": bundleURL.path,
                                "error": error.localizedDescription
                            ]
                        )
                    }
                }
            }
            return device.makeDefaultLibrary()
        }()

        guard let library else {
            AppLogger.shared.error("Failed to load Metal library from bundle or default device library", category: .ui)
            return nil
        }
        
        guard let vertexFunction = library.makeFunction(name: "list_vertex"),
              let fragmentFunction = library.makeFunction(name: "list_fragment") else {
            AppLogger.shared.error(
                "Failed to locate required Metal shader functions",
                category: .ui,
                metadata: [
                    "vertex": "list_vertex",
                    "fragment": "list_fragment"
                ]
            )
            return nil
        }
        
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vertexFunction
        desc.fragmentFunction = fragmentFunction
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        desc.colorAttachments[0].isBlendingEnabled = true
        desc.colorAttachments[0].rgbBlendOperation = .add
        desc.colorAttachments[0].alphaBlendOperation = .add
        desc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        desc.colorAttachments[0].sourceAlphaBlendFactor = .sourceAlpha
        desc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        desc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        
        do {
            return try device.makeRenderPipelineState(descriptor: desc)
        } catch {
            AppLogger.shared.error(
                "Metal pipeline creation failed",
                category: .ui,
                metadata: ["error": error.localizedDescription]
            )
            return nil
        }
    }

    
    static func makeSampler(device: MTLDevice) -> MTLSamplerState {
        let desc = MTLSamplerDescriptor()
        desc.minFilter = .linear
        desc.magFilter = .linear
        return device.makeSamplerState(descriptor: desc)!
    }

    func cleanup() {
        thumbnailAtlas.reset()
        files.removeAll()
        requestedThumbnails.removeAll()
        thumbnailInfos.removeAll()
        pendingThumbnails.removeAll()
        vertices.removeAll()
        hoverSprings.removeAll()
        selectionSprings.removeAll()
        pulseStartTimes.removeAll()
    }
}
