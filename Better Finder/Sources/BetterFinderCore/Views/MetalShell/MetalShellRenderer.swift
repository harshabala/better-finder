import AppKit
import MetalKit

enum MetalShellRendererError: Error {
    case commandQueueUnavailable
    case pipelineCreationFailed(Error)
    case samplerCreationFailed
}

final class MetalShellRenderer: NSObject, MTKViewDelegate {
    struct Vertex {
        var position: SIMD2<Float>
        var texCoord: SIMD2<Float>
        var color: SIMD4<Float>
        var clipRect: SIMD4<Float>
    }

    struct Uniforms {
        var viewportSize: SIMD2<Float>
    }

    struct Layout {
        let toolbar: CGRect
        let sidebar: CGRect
        let inspector: CGRect
        let content: CGRect
    }

    struct SidebarRow {
        let title: String
    }

    struct InspectorCard {
        let title: String
        let value: String
    }

    private struct BatchCounts {
        var background: Int = 0
        var titleText: Int = 0
        var labelText: Int = 0
    }

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let pipelineState: MTLRenderPipelineState
    private let samplerState: MTLSamplerState
    private let whiteTexture: MTLTexture

    private let titleAtlas: MetalGlyphAtlas
    private let labelAtlas: MetalGlyphAtlas
    private let listRenderer: MetalListRenderer

    private var shellVertexBuffer: MTLBuffer
    private var shellUniformBuffer: MTLBuffer
    private var shellVertices: [Vertex] = []
    private var batchCounts = BatchCounts()

    private var lastFrameTime: CFTimeInterval = CACurrentMediaTime()
    private(set) var currentLayout: Layout = Layout(toolbar: .zero, sidebar: .zero, inspector: .zero, content: .zero)

    private var sidebarRows: [SidebarRow] = []
    private var selectedSidebarIndex: Int = 0
    private var hoveredSidebarIndex: Int?
    private var inspectorCards: [InspectorCard] = []
    private var currentDirectory: String = ""

    init(device: MTLDevice, listRenderer: MetalListRenderer) throws {
        self.device = device
        self.listRenderer = listRenderer
        guard let queue = device.makeCommandQueue() else {
            throw MetalShellRendererError.commandQueueUnavailable
        }
        self.commandQueue = queue
        self.pipelineState = try MetalShellRenderer.makePipeline(device: device)
        self.samplerState = try MetalShellRenderer.makeSampler(device: device)

        let whiteDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: 1,
            height: 1,
            mipmapped: false
        )
        whiteDesc.usage = [.shaderRead]
        whiteDesc.storageMode = .shared
        self.whiteTexture = device.makeTexture(descriptor: whiteDesc)!
        var whitePixel: UInt32 = 0xFFFFFFFF
        whiteTexture.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &whitePixel, bytesPerRow: 4)

        self.titleAtlas = MetalGlyphAtlas(device: device, font: DesignSystem.Typography.headingMedium.nsFont)
        self.labelAtlas = MetalGlyphAtlas(device: device, font: DesignSystem.Typography.bodySmall.nsFont)

        self.shellVertexBuffer = device.makeBuffer(length: MemoryLayout<Vertex>.stride * 120000, options: [])!
        self.shellUniformBuffer = device.makeBuffer(length: MemoryLayout<Uniforms>.stride, options: [])!
        super.init()
        shellVertices.reserveCapacity(80000)
    }

    func setSidebar(rows: [SidebarRow], selectedIndex: Int, hoveredIndex: Int?) {
        sidebarRows = rows
        selectedSidebarIndex = selectedIndex
        hoveredSidebarIndex = hoveredIndex
    }

    func setInspector(cards: [InspectorCard]) {
        inspectorCards = cards
    }

    func setCurrentDirectory(_ path: String) {
        currentDirectory = path
    }

    func layout(for size: CGSize) -> Layout {
        let toolbarHeight: CGFloat = 46
        let sidebarWidth: CGFloat = max(200, DesignSystem.Layout.sidebarMinWidth)
        let inspectorWidth: CGFloat = max(260, DesignSystem.Layout.inspectorMinWidth)
        let toolbar = CGRect(x: 0, y: 0, width: size.width, height: toolbarHeight)
        let sidebar = CGRect(x: 0, y: toolbarHeight, width: sidebarWidth, height: size.height - toolbarHeight)
        let inspector = CGRect(
            x: size.width - inspectorWidth,
            y: toolbarHeight,
            width: inspectorWidth,
            height: size.height - toolbarHeight
        )
        let content = CGRect(
            x: sidebar.maxX,
            y: toolbarHeight,
            width: max(0, size.width - sidebarWidth - inspectorWidth),
            height: size.height - toolbarHeight
        )
        return Layout(toolbar: toolbar, sidebar: sidebar, inspector: inspector, content: content)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable,
              let descriptor = view.currentRenderPassDescriptor else { return }

        let now = CACurrentMediaTime()
        let delta = now - lastFrameTime
        lastFrameTime = now

        currentLayout = layout(for: view.bounds.size)

        // Prepare the list renderer in shell coordinates so we can encode it in the same pass.
        listRenderer.viewportSize = currentLayout.content.size
        listRenderer.renderOrigin = currentLayout.content.origin
        listRenderer.prepareFrame(delta: delta)

        buildShellVertices(in: view.bounds.size)

        let uniforms = Uniforms(viewportSize: SIMD2<Float>(Float(view.bounds.width), Float(view.bounds.height)))
        shellUniformBuffer.contents().copyMemory(from: [uniforms], byteCount: MemoryLayout<Uniforms>.stride)

        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else { return }

        encodeShell(in: encoder)
        listRenderer.encodePrepared(in: encoder)

        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private func buildShellVertices(in size: CGSize) {
        shellVertices.removeAll(keepingCapacity: true)
        guard size.width > 0, size.height > 0 else { return }

        var bgVertices: [Vertex] = []
        var titleVertices: [Vertex] = []
        var labelVertices: [Vertex] = []

        let viewport = CGRect(origin: .zero, size: size)
        let bg = DesignSystem.Colors.background.nsColor.toFloat4()
        let surface = DesignSystem.Colors.surfaceBase.nsColor.toFloat4()
        let separator = DesignSystem.Colors.separator.nsColor.toFloat4()
        let primary = DesignSystem.Colors.textPrimary.nsColor.toFloat4()
        let secondary = DesignSystem.Colors.textSecondary.nsColor.toFloat4()
        let selection = DesignSystem.Colors.selection.nsColor.toFloat4()
        let hover = DesignSystem.Colors.surfaceHover.nsColor.toFloat4()

        appendQuad(rect: viewport, texRect: fullTexRect, color: bg, clipRect: viewport, to: &bgVertices)
        appendQuad(rect: currentLayout.toolbar, texRect: fullTexRect, color: surface, clipRect: viewport, to: &bgVertices)
        appendQuad(rect: currentLayout.sidebar, texRect: fullTexRect, color: surface, clipRect: viewport, to: &bgVertices)
        appendQuad(rect: currentLayout.inspector, texRect: fullTexRect, color: surface, clipRect: viewport, to: &bgVertices)

        let toolbarLine = CGRect(
            x: currentLayout.toolbar.minX,
            y: currentLayout.toolbar.maxY - 1,
            width: currentLayout.toolbar.width,
            height: 1
        )
        appendQuad(rect: toolbarLine, texRect: fullTexRect, color: separator, clipRect: viewport, to: &bgVertices)
        appendQuad(
            rect: CGRect(x: currentLayout.sidebar.maxX - 1, y: currentLayout.sidebar.minY, width: 1, height: currentLayout.sidebar.height),
            texRect: fullTexRect,
            color: separator,
            clipRect: viewport,
            to: &bgVertices
        )
        appendQuad(
            rect: CGRect(x: currentLayout.inspector.minX, y: currentLayout.inspector.minY, width: 1, height: currentLayout.inspector.height),
            texRect: fullTexRect,
            color: separator,
            clipRect: viewport,
            to: &bgVertices
        )

        let titleRect = CGRect(x: 16, y: 10, width: currentLayout.toolbar.width - 32, height: 24)
        _ = appendText(
            "Better Finder Metal Shell",
            in: titleRect,
            clipRect: currentLayout.toolbar,
            color: primary,
            atlas: titleAtlas,
            to: &titleVertices
        )

        if !currentDirectory.isEmpty {
            let pathRect = CGRect(
                x: 300,
                y: 14,
                width: max(180, currentLayout.toolbar.width - 520),
                height: 18
            )
            _ = appendText(currentDirectory, in: pathRect, clipRect: currentLayout.toolbar, color: secondary, atlas: labelAtlas, to: &labelVertices)
        }

        _ = appendText(
            "SIDEBAR",
            in: CGRect(x: currentLayout.sidebar.minX + 14, y: currentLayout.sidebar.minY + 10, width: currentLayout.sidebar.width - 28, height: 16),
            clipRect: currentLayout.sidebar,
            color: secondary,
            atlas: labelAtlas,
            to: &labelVertices
        )

        let sidebarStartY = currentLayout.sidebar.minY + 34
        let sidebarRowHeight: CGFloat = 30
        for (index, row) in sidebarRows.enumerated() {
            let rect = CGRect(
                x: currentLayout.sidebar.minX + 8,
                y: sidebarStartY + CGFloat(index) * sidebarRowHeight,
                width: currentLayout.sidebar.width - 16,
                height: sidebarRowHeight
            )
            if index == selectedSidebarIndex {
                appendRoundedRect(rect.insetBy(dx: 2, dy: 2), radius: 6, color: selection, clipRect: currentLayout.sidebar, to: &bgVertices)
            } else if index == hoveredSidebarIndex {
                appendRoundedRect(rect.insetBy(dx: 2, dy: 2), radius: 6, color: hover, clipRect: currentLayout.sidebar, to: &bgVertices)
            }

            let textColor = index == selectedSidebarIndex ? primary : secondary
            _ = appendText(
                row.title,
                in: rect.insetBy(dx: 10, dy: 6),
                clipRect: currentLayout.sidebar,
                color: textColor,
                atlas: labelAtlas,
                to: &labelVertices
            )
        }

        _ = appendText(
            "INSPECTOR",
            in: CGRect(x: currentLayout.inspector.minX + 14, y: currentLayout.inspector.minY + 10, width: currentLayout.inspector.width - 28, height: 16),
            clipRect: currentLayout.inspector,
            color: secondary,
            atlas: labelAtlas,
            to: &labelVertices
        )

        let cardStartY = currentLayout.inspector.minY + 34
        let cardHeight: CGFloat = 72
        let cardSpacing: CGFloat = 10
        for (index, card) in inspectorCards.prefix(5).enumerated() {
            let cardRect = CGRect(
                x: currentLayout.inspector.minX + 10,
                y: cardStartY + CGFloat(index) * (cardHeight + cardSpacing),
                width: currentLayout.inspector.width - 20,
                height: cardHeight
            )
            appendRoundedRect(cardRect, radius: 8, color: hover, clipRect: currentLayout.inspector, to: &bgVertices)
            _ = appendText(
                card.title,
                in: CGRect(x: cardRect.minX + 10, y: cardRect.minY + 8, width: cardRect.width - 20, height: 16),
                clipRect: currentLayout.inspector,
                color: secondary,
                atlas: labelAtlas,
                to: &labelVertices
            )
            _ = appendText(
                card.value,
                in: CGRect(x: cardRect.minX + 10, y: cardRect.minY + 28, width: cardRect.width - 20, height: 32),
                clipRect: currentLayout.inspector,
                color: primary,
                atlas: labelAtlas,
                to: &labelVertices
            )
        }

        shellVertices.append(contentsOf: bgVertices)
        let bgCount = bgVertices.count
        shellVertices.append(contentsOf: titleVertices)
        let titleCount = titleVertices.count
        shellVertices.append(contentsOf: labelVertices)
        let labelCount = labelVertices.count

        batchCounts = BatchCounts(background: bgCount, titleText: titleCount, labelText: labelCount)

        if !shellVertices.isEmpty {
            let count = min(shellVertices.count, shellVertexBuffer.length / MemoryLayout<Vertex>.stride)
            shellVertexBuffer.contents().copyMemory(from: shellVertices, byteCount: count * MemoryLayout<Vertex>.stride)
        }
    }

    private func encodeShell(in encoder: MTLRenderCommandEncoder) {
        encoder.setRenderPipelineState(pipelineState)
        encoder.setVertexBuffer(shellVertexBuffer, offset: 0, index: 0)
        encoder.setVertexBuffer(shellUniformBuffer, offset: 0, index: 1)
        encoder.setFragmentSamplerState(samplerState, index: 0)

        var cursor = 0
        if batchCounts.background > 0 {
            encoder.setFragmentTexture(whiteTexture, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: cursor, vertexCount: batchCounts.background)
            cursor += batchCounts.background
        }
        if batchCounts.titleText > 0 {
            encoder.setFragmentTexture(titleAtlas.texture, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: cursor, vertexCount: batchCounts.titleText)
            cursor += batchCounts.titleText
        }
        if batchCounts.labelText > 0 {
            encoder.setFragmentTexture(labelAtlas.texture, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: cursor, vertexCount: batchCounts.labelText)
        }
    }

    private let fullTexRect = CGRect(x: 0, y: 0, width: 1, height: 1)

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

    private func appendRoundedRect(_ rect: CGRect, radius _: CGFloat, color: SIMD4<Float>, clipRect: CGRect, to vertices: inout [Vertex]) {
        appendQuad(rect: rect, texRect: fullTexRect, color: color, clipRect: clipRect, to: &vertices)
    }

    private func appendQuad(rect: CGRect, texRect: CGRect, color: SIMD4<Float>, clipRect: CGRect, to vertices: inout [Vertex]) {
        let x = Float(rect.minX)
        let y = Float(rect.minY)
        let w = Float(rect.width)
        let h = Float(rect.height)
        let u0 = Float(texRect.minX)
        let v0 = Float(texRect.minY)
        let u1 = Float(texRect.maxX)
        let v1 = Float(texRect.maxY)

        let clip = SIMD4<Float>(Float(clipRect.minX), Float(clipRect.minY), Float(clipRect.width), Float(clipRect.height))

        vertices.append(Vertex(position: [x, y], texCoord: [u0, v0], color: color, clipRect: clip))
        vertices.append(Vertex(position: [x + w, y], texCoord: [u1, v0], color: color, clipRect: clip))
        vertices.append(Vertex(position: [x, y + h], texCoord: [u0, v1], color: color, clipRect: clip))
        vertices.append(Vertex(position: [x + w, y], texCoord: [u1, v0], color: color, clipRect: clip))
        vertices.append(Vertex(position: [x + w, y + h], texCoord: [u1, v1], color: color, clipRect: clip))
        vertices.append(Vertex(position: [x, y + h], texCoord: [u0, v1], color: color, clipRect: clip))
    }

    private static func makePipeline(device: MTLDevice) throws -> MTLRenderPipelineState {
        do {
            let library = try device.makeLibrary(source: shaderSource, options: nil)
            let pipeline = MTLRenderPipelineDescriptor()
            pipeline.vertexFunction = library.makeFunction(name: "vertex_main")
            pipeline.fragmentFunction = library.makeFunction(name: "fragment_main")
            pipeline.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline.colorAttachments[0].isBlendingEnabled = true
            pipeline.colorAttachments[0].rgbBlendOperation = .add
            pipeline.colorAttachments[0].alphaBlendOperation = .add
            pipeline.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
            pipeline.colorAttachments[0].sourceAlphaBlendFactor = .sourceAlpha
            pipeline.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            pipeline.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try device.makeRenderPipelineState(descriptor: pipeline)
        } catch {
            print("[MetalShellRenderer] Failed to create pipeline: \(error)")
            throw MetalShellRendererError.pipelineCreationFailed(error)
        }
    }

    private static func makeSampler(device: MTLDevice) throws -> MTLSamplerState {
        let descriptor = MTLSamplerDescriptor()
        descriptor.minFilter = .linear
        descriptor.magFilter = .linear
        descriptor.sAddressMode = .clampToEdge
        descriptor.tAddressMode = .clampToEdge
        guard let sampler = device.makeSamplerState(descriptor: descriptor) else {
            throw MetalShellRendererError.samplerCreationFailed
        }
        return sampler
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
