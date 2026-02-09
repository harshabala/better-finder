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
    private let pipelineState: MTLRenderPipelineState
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
    private var hoverAlphas: [Int: Float] = [:]
    private var selectionAlphas: [Int: Float] = [:]
    private var pulseStartTimes: [Int: CFTimeInterval] = [:]
    private var breadcrumbAlpha: Float = 0
    private var lastBreadcrumb: String?
    private var frameDelta: CFTimeInterval = 1.0 / 60.0
    private var lastPrefetchAnchor: Int = -1
    private var lastPrefetchTime: CFTimeInterval = 0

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

    init(device: MTLDevice) {
        self.device = device
        self.commandQueue = device.makeCommandQueue()!
        self.pipelineState = MetalListRenderer.makePipeline(device: device)
        self.samplerState = MetalListRenderer.makeSampler(device: device)

        let whiteDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        whiteDesc.usage = [.shaderRead]
        whiteDesc.storageMode = .shared
        self.whiteTexture = device.makeTexture(descriptor: whiteDesc)!
        var whitePixel: UInt32 = 0xFFFFFFFF
        whiteTexture.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &whitePixel, bytesPerRow: 4)

        self.nameAtlas = MetalGlyphAtlas(device: device, font: DesignSystem.Typography.bodyMedium.nsFont)
        self.secondaryAtlas = MetalGlyphAtlas(device: device, font: DesignSystem.Typography.bodySmall.nsFont)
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
        
        // Log stalls in debug builds
        #if DEBUG
        if frameDuration > 0.016 {
            print("[MetalListRenderer] Stall: \(String(format: "%.2f", frameDuration * 1000))ms (dropped frame)")
        }
        #endif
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
        let backgroundColor = DesignSystem.Colors.background.nsColor.toFloat4()
        appendQuad(
            rect: CGRect(x: 0, y: 0, width: visibleWidth, height: visibleHeight),
            texRect: CGRect(x: 0, y: 0, width: 1, height: 1),
            color: backgroundColor,
            clipRect: viewportClip,
            to: &backgroundVertices
        )

        let selectionColor = DesignSystem.Colors.selection.nsColor.toFloat4()
        let hoverColor = DesignSystem.Colors.surfaceHover.nsColor.toFloat4()
        let textPrimary = DesignSystem.Colors.textPrimary.nsColor.toFloat4()
        let textSecondary = DesignSystem.Colors.textSecondary.nsColor.toFloat4()
        let textTertiary = DesignSystem.Colors.textTertiary.nsColor.toFloat4()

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
                        icon = icon.tinted(with: DesignSystem.Colors.textSecondary.nsColor)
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
                let y = CGFloat(row) * rowHeight - scrollOffset
                let rowRect = CGRect(x: 0, y: y, width: visibleWidth, height: rowHeight)
                let rowClip = rowRect
                let hoverAlpha = hoverAlpha(for: row)
                let selectionAlpha = selectionAlpha(for: row)
                let pulseAlpha = pulse(for: row)

                if selectionAlpha > 0.01 {
                    let animatedSelection = SIMD4<Float>(selectionColor.x, selectionColor.y, selectionColor.z, selectionColor.w * selectionAlpha)
                    appendRoundedRect(rowRect.insetBy(dx: 6, dy: 2), radius: 6, color: animatedSelection, clipRect: rowClip, to: &backgroundVertices)
                } else if hoverIndex == row {
                    let animatedHover = SIMD4<Float>(hoverColor.x, hoverColor.y, hoverColor.z, hoverColor.w * hoverAlpha)
                    appendRoundedRect(rowRect.insetBy(dx: 6, dy: 2), radius: 6, color: animatedHover, clipRect: rowClip, to: &backgroundVertices)
                }

                let iconHighlightAlpha = max(selectionAlpha * 0.5, hoverAlpha * 0.35)
                if iconHighlightAlpha > 0.01 {
                    let iconHighlightColor = SIMD4<Float>(selectionColor.x, selectionColor.y, selectionColor.z, iconHighlightAlpha)
                    let highlightRect = metrics.iconFrame.insetBy(dx: -4, dy: -3).offsetBy(dx: 0, dy: y)
                    appendRoundedRect(highlightRect, radius: 6, color: iconHighlightColor, clipRect: rowClip, to: &backgroundVertices)
                }

                if pulseAlpha > 0.01 {
                    let pulseColor = SIMD4<Float>(selectionColor.x, selectionColor.y, selectionColor.z, 0.35 * pulseAlpha)
                    let pulseRect = rowRect.insetBy(dx: 4, dy: 1).insetBy(dx: -2 * CGFloat(pulseAlpha), dy: -1 * CGFloat(pulseAlpha))
                    appendRoundedRect(pulseRect, radius: 8, color: pulseColor, clipRect: rowClip, to: &backgroundVertices)
                }

                let iconRect = metrics.iconFrame.offsetBy(dx: 0, dy: y)
                if let thumbInfo = thumbnailInfo(for: file, size: thumbnailSize) {
                    appendQuad(rect: iconRect, texRect: thumbInfo.texRect, color: SIMD4<Float>(1, 1, 1, 1), clipRect: rowClip, to: &thumbnailVertices)
                } else {
                    let iconStyle: IconSystem.IconStyle = file.isDirectory ? .colored : .monotone
                    var icon = IconSystem.icon(for: file, style: iconStyle)
                    if iconStyle == .monotone {
                        let config = NSImage.SymbolConfiguration(pointSize: DesignSystem.Layout.iconSizeMedium, weight: .regular)
                        icon = icon.withSymbolConfiguration(config) ?? icon
                        icon = icon.tinted(with: DesignSystem.Colors.textSecondary.nsColor)
                    }

                    let iconKey = iconCacheKey(for: file, style: iconStyle)
                    let iconInfo = iconAtlas.iconInfo(for: iconKey, image: icon, size: metrics.iconFrame.size)
                    appendQuad(rect: iconRect, texRect: iconInfo.texRect, color: SIMD4<Float>(1, 1, 1, 1), clipRect: rowClip, to: &iconVertices)
                }

                let nameRect = metrics.nameFrame.offsetBy(dx: 0, dy: y)
                let nameClip = CGRect(x: nameRect.minX, y: rowRect.minY, width: nameRect.width, height: rowRect.height)
                _ = appendText(file.name, in: nameRect, clipRect: nameClip, color: textPrimary, atlas: nameAtlas, to: &textVertices)

                let dateRect = metrics.dateFrame.offsetBy(dx: 0, dy: y)
                let dateClip = CGRect(x: dateRect.minX, y: rowRect.minY, width: dateRect.width, height: rowRect.height)
                _ = appendText(file.relativeDateString, in: dateRect, clipRect: dateClip, color: textTertiary, atlas: secondaryAtlas, to: &secondaryVertices)

                let sizeRect = metrics.sizeFrame.offsetBy(dx: 0, dy: y)
                let sizeText = file.isDirectory ? "--" : file.humanSize
                let sizeClip = CGRect(x: sizeRect.minX, y: rowRect.minY, width: sizeRect.width, height: rowRect.height)
                _ = appendText(sizeText, in: sizeRect, clipRect: sizeClip, color: textSecondary, atlas: secondaryAtlas, to: &secondaryVertices)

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
                    _ = appendText(pathText, in: pathRect, clipRect: pathClip, color: textTertiary, atlas: secondaryAtlas, to: &secondaryVertices)
                }

                if selectionAlpha > 0.01 {
                    let underlineColor = SIMD4<Float>(selectionColor.x, selectionColor.y, selectionColor.z, 0.7 * selectionAlpha)
                    let underlineRect = CGRect(x: metrics.iconFrame.minX, y: rowRect.maxY - 2, width: rowRect.width - metrics.iconFrame.minX - 10, height: 2)
                    appendQuad(rect: underlineRect, texRect: CGRect(x: 0, y: 0, width: 1, height: 1), color: underlineColor, clipRect: rowClip, to: &backgroundVertices)
                }
            }
            prefetchThumbnailsAround(visibleMin: visibleMinIndex, visibleMax: visibleMaxIndex, prefetchSize: thumbnailSize, aheadCount: 80)
        }

        // Drop hover entries for rows outside the viewport to keep map bounded.
        if !hoverAlphas.isEmpty {
            for key in hoverAlphas.keys where key < visibleMinIndex - 10 || key > visibleMaxIndex + 10 {
                hoverAlphas.removeValue(forKey: key)
            }
        }
        if !selectionAlphas.isEmpty {
            for key in selectionAlphas.keys where key < visibleMinIndex - 10 || key > visibleMaxIndex + 10 {
                selectionAlphas.removeValue(forKey: key)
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
        let current = hoverAlphas[row] ?? 0.0
        let speed: Float = 12.0
        let dt = Float(min(frameDelta, 1.0 / 30.0))
        let next = current + (target - current) * min(1.0, dt * speed)
        hoverAlphas[row] = next
        return next
    }

    private func selectionAlpha(for row: Int) -> Float {
        let target: Float = selectedIndices.contains(row) ? 1.0 : 0.0
        let current = selectionAlphas[row] ?? 0.0
        let speed: Float = 10.0
        let dt = Float(min(frameDelta, 1.0 / 30.0))
        let next = current + (target - current) * min(1.0, dt * speed)
        selectionAlphas[row] = next
        return next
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

    private func approach(current: Float, target: Float, speed: Float) -> Float {
        let dt = Float(min(frameDelta, 1.0 / 30.0))
        return current + (target - current) * min(1.0, dt * speed)
    }

    private func appendBreadcrumb(_ text: String, alpha: Float, viewportClip: CGRect, toBackground bg: inout [Vertex], toText textVertices: inout [Vertex]) {
        guard alpha > 0.01 else { return }
        let paddingX: CGFloat = 10
        let maxWidth = viewportClip.width * 0.6
        let textWidth = min(secondaryAtlas.measureWidth(text), maxWidth - paddingX * 2)
        let pillWidth = textWidth + paddingX * 2
        let pillHeight: CGFloat = 20
        let x: CGFloat = 12
        let y: CGFloat = viewportClip.height - pillHeight - 10
        let pillRect = CGRect(x: x, y: y, width: pillWidth, height: pillHeight)
        let pillColor = SIMD4<Float>(0, 0, 0, 0.25 * alpha)
        appendRoundedRect(pillRect, radius: 8, color: pillColor, clipRect: viewportClip, to: &bg)

        let textRect = CGRect(x: x + paddingX, y: y, width: pillWidth - paddingX * 2, height: pillHeight)
        let textColor = SIMD4<Float>(1, 1, 1, 0.9 * alpha)
        _ = appendText(text, in: textRect, clipRect: pillRect, color: textColor, atlas: secondaryAtlas, to: &textVertices)
    }

    private func appendScrollbar(viewport: CGRect, to vertices: inout [Vertex]) {
        let trackWidth: CGFloat = 3
        let padding: CGFloat = 6
        let trackHeight = viewport.height - padding * 2
        let trackX = viewport.width - trackWidth - 3
        let trackRect = CGRect(x: trackX, y: padding, width: trackWidth, height: trackHeight)

        let maxOffset = max(0, contentHeight - viewport.height)
        let ratio = maxOffset > 0 ? scrollOffset / maxOffset : 0
        let minThumb: CGFloat = 24
        let thumbHeight = max(minThumb, trackHeight * (viewport.height / contentHeight))
        let maxThumbY = max(0, trackHeight - thumbHeight)
        let thumbY = trackRect.minY + maxThumbY * ratio
        let thumbRect = CGRect(x: trackRect.minX, y: thumbY, width: trackRect.width, height: thumbHeight)

        let trackColor = SIMD4<Float>(0, 0, 0, 0.06)
        let thumbColor = SIMD4<Float>(0, 0, 0, 0.18)
        appendRoundedRect(trackRect, radius: 2, color: trackColor, clipRect: viewport, to: &vertices)
        appendRoundedRect(thumbRect, radius: 2, color: thumbColor, clipRect: viewport, to: &vertices)
    }

    private func appendMarqueeBorder(_ rect: CGRect, color: SIMD4<Float>, clipRect: CGRect, to vertices: inout [Vertex]) {
        let thickness: CGFloat = 1.0
        let top = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: thickness)
        let bottom = CGRect(x: rect.minX, y: rect.maxY - thickness, width: rect.width, height: thickness)
        let left = CGRect(x: rect.minX, y: rect.minY, width: thickness, height: rect.height)
        let right = CGRect(x: rect.maxX - thickness, y: rect.minY, width: thickness, height: rect.height)
        appendQuad(rect: top, texRect: CGRect(x: 0, y: 0, width: 1, height: 1), color: color, clipRect: clipRect, to: &vertices)
        appendQuad(rect: bottom, texRect: CGRect(x: 0, y: 0, width: 1, height: 1), color: color, clipRect: clipRect, to: &vertices)
        appendQuad(rect: left, texRect: CGRect(x: 0, y: 0, width: 1, height: 1), color: color, clipRect: clipRect, to: &vertices)
        appendQuad(rect: right, texRect: CGRect(x: 0, y: 0, width: 1, height: 1), color: color, clipRect: clipRect, to: &vertices)
    }

    private func prefetchThumbnailsAround(visibleMin: Int, visibleMax: Int, prefetchSize: CGSize, aheadCount: Int) {
        guard !files.isEmpty else { return }
        let anchor = (visibleMin + visibleMax) / 2
        let now = CACurrentMediaTime()
        if abs(anchor - lastPrefetchAnchor) < 8 && (now - lastPrefetchTime) < 0.2 {
            return
        }

        let start = max(0, visibleMax + 1)
        let end = min(files.count - 1, visibleMax + max(24, aheadCount))
        guard end >= start else { return }

        var urls: [URL] = []
        urls.reserveCapacity(min(64, end - start + 1))
        var idx = start
        while idx <= end && urls.count < 64 {
            let file = files[idx]
            if !file.isDirectory && ThumbnailManager.shared.supportsThumbnail(for: file.url) {
                urls.append(file.url)
            }
            idx += 1
        }

        if !urls.isEmpty {
            ThumbnailManager.shared.prefetchThumbnails(for: urls, size: prefetchSize)
        }
        lastPrefetchAnchor = anchor
        lastPrefetchTime = now
    }

    func resetThumbnailCache() {
        thumbnailQueue.sync {
            pendingThumbnails.removeAll()
        }
        requestedThumbnails.removeAll()
        thumbnailInfos.removeAll()
        thumbnailAtlas.reset()
    }

    private func processPendingThumbnails() {
        var items: [(String, NSImage, CGSize)] = []
        thumbnailQueue.sync {
            items = pendingThumbnails
            pendingThumbnails.removeAll()
        }
        guard !items.isEmpty else { return }
        for (key, image, size) in items {
            thumbnailInfos[key] = thumbnailAtlas.thumbnailInfo(for: key, image: image, size: size)
        }
    }

    private func enqueueThumbnail(key: String, image: NSImage, size: CGSize) {
        thumbnailQueue.async {
            self.pendingThumbnails.append((key, image, size))
        }
    }

    private func thumbnailInfo(for file: FileMetadata, size: CGSize) -> MetalThumbnailAtlas.ThumbnailInfo? {
        guard ThumbnailManager.shared.supportsThumbnail(for: file.url) else { return nil }
        let key = thumbnailKey(for: file, size: size)
        if let info = thumbnailInfos[key] {
            return info
        }

        if let cached = ThumbnailManager.shared.cachedThumbnail(for: file.url, size: size) {
            let info = thumbnailAtlas.thumbnailInfo(for: key, image: cached, size: size)
            thumbnailInfos[key] = info
            return info
        }

        if !requestedThumbnails.contains(key) {
            requestedThumbnails.insert(key)
            ThumbnailManager.shared.requestThumbnail(for: file.url, size: size) { [weak self] image in
                guard let self, let image else { return }
                DispatchQueue.main.async {
                    self.enqueueThumbnail(key: key, image: image, size: size)
                }
            }
        }
        return nil
    }

    private func thumbnailKey(for file: FileMetadata, size: CGSize) -> String {
        let mod = Int(file.modificationDate.timeIntervalSince1970)
        return "\(file.url.path)|\(mod)|\(Int(size.width))"
    }

    private struct GridLayout {
        let columns: Int
        let itemSize: CGSize
        let spacing: CGFloat
        let inset: CGFloat
    }

    private func gridLayout(for width: CGFloat) -> GridLayout {
        let inset: CGFloat = 16
        let spacing: CGFloat = 16
        let targetWidth: CGFloat = 150
        let available = max(0, width - inset * 2)
        let columns = max(1, Int((available + spacing) / (targetWidth + spacing)))
        let actualWidth = (available - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        let itemHeight = actualWidth + 36
        return GridLayout(columns: columns, itemSize: CGSize(width: actualWidth, height: itemHeight), spacing: spacing, inset: inset)
    }

    private func iconCacheKey(for file: FileMetadata, style: IconSystem.IconStyle) -> String {
        let ext = file.url.pathExtension.lowercased()
        let base = file.isDirectory ? "dir" : (ext.isEmpty ? "file" : ext)
        return "\(style.rawValue)-\(base)"
    }

    private static func makePipeline(device: MTLDevice) -> MTLRenderPipelineState {
        let library = try? device.makeLibrary(source: MetalListRenderer.shaderSource, options: nil)
        let pipeline = MTLRenderPipelineDescriptor()
        pipeline.vertexFunction = library?.makeFunction(name: "vertex_main")
        pipeline.fragmentFunction = library?.makeFunction(name: "fragment_main")
        pipeline.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline.colorAttachments[0].isBlendingEnabled = true
        pipeline.colorAttachments[0].rgbBlendOperation = .add
        pipeline.colorAttachments[0].alphaBlendOperation = .add
        pipeline.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        pipeline.colorAttachments[0].sourceAlphaBlendFactor = .sourceAlpha
        pipeline.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        pipeline.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        return try! device.makeRenderPipelineState(descriptor: pipeline)
    }

    private static func makeSampler(device: MTLDevice) -> MTLSamplerState {
        let descriptor = MTLSamplerDescriptor()
        descriptor.minFilter = .linear
        descriptor.magFilter = .linear
        descriptor.sAddressMode = .clampToEdge
        descriptor.tAddressMode = .clampToEdge
        return device.makeSamplerState(descriptor: descriptor)!
    }

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct VertexIn {
        float2 position;
        float2 texCoord;
        float4 color;
        float4 clipRect;
    };

    struct VertexOut {
        float4 position [[position]];
        float2 texCoord;
        float4 color;
        float2 screenPos;
        float4 clipRect;
    };

    struct Uniforms {
        float2 viewportSize;
    };

    vertex VertexOut vertex_main(const device VertexIn* vertices [[buffer(0)]],
                                 constant Uniforms& uniforms [[buffer(1)]],
                                 uint vid [[vertex_id]]) {
        VertexOut out;
        float2 pos = vertices[vid].position;
        float2 ndc;
        ndc.x = (pos.x / uniforms.viewportSize.x) * 2.0 - 1.0;
        ndc.y = 1.0 - (pos.y / uniforms.viewportSize.y) * 2.0;
        out.position = float4(ndc, 0.0, 1.0);
        out.texCoord = vertices[vid].texCoord;
        out.color = vertices[vid].color;
        out.screenPos = vertices[vid].position;
        out.clipRect = vertices[vid].clipRect;
        return out;
    }

    fragment float4 fragment_main(VertexOut in [[stage_in]],
                                  texture2d<float> tex [[texture(0)]],
                                  sampler smp [[sampler(0)]]) {
        float2 p = in.screenPos;
        float4 clip = in.clipRect;
        if (p.x < clip.x || p.x > (clip.x + clip.z) || p.y < clip.y || p.y > (clip.y + clip.w)) {
            discard_fragment();
        }
        float4 sample = tex.sample(smp, in.texCoord);
        return sample * in.color;
    }
    """
}

private extension NSColor {
    func toFloat4() -> SIMD4<Float> {
        let color = usingColorSpace(.deviceRGB) ?? self
        return SIMD4<Float>(Float(color.redComponent), Float(color.greenComponent), Float(color.blueComponent), Float(color.alphaComponent))
    }
}
