import AppKit
import MetalKit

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

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let pipelineState: MTLRenderPipelineState
    private let samplerState: MTLSamplerState
    private let whiteTexture: MTLTexture

    private let titleAtlas: MetalGlyphAtlas
    private let labelAtlas: MetalGlyphAtlas

    private var vertexBuffer: MTLBuffer
    private var uniformBuffer: MTLBuffer
    private var vertices: [Vertex] = []

    private struct Layout {
        let toolbar: CGRect
        let sidebar: CGRect
        let inspector: CGRect
        let content: CGRect
    }

    init(device: MTLDevice) {
        self.device = device
        self.commandQueue = device.makeCommandQueue()!
        self.pipelineState = MetalShellRenderer.makePipeline(device: device)
        self.samplerState = MetalShellRenderer.makeSampler(device: device)

        let whiteDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        whiteDesc.usage = [.shaderRead]
        whiteDesc.storageMode = .shared
        self.whiteTexture = device.makeTexture(descriptor: whiteDesc)!
        var whitePixel: UInt32 = 0xFFFFFFFF
        whiteTexture.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &whitePixel, bytesPerRow: 4)

        self.titleAtlas = MetalGlyphAtlas(device: device, font: DesignSystem.Typography.headingMedium.nsFont)
        self.labelAtlas = MetalGlyphAtlas(device: device, font: DesignSystem.Typography.bodySmall.nsFont)

        self.vertexBuffer = device.makeBuffer(length: MemoryLayout<Vertex>.stride * 60000, options: [])!
        self.uniformBuffer = device.makeBuffer(length: MemoryLayout<Uniforms>.stride, options: [])!
        super.init()
        vertices.reserveCapacity(30000)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable,
              let descriptor = view.currentRenderPassDescriptor else { return }

        buildVertices(in: view.bounds.size)

        let uniforms = Uniforms(viewportSize: SIMD2<Float>(Float(view.bounds.width), Float(view.bounds.height)))
        uniformBuffer.contents().copyMemory(from: [uniforms], byteCount: MemoryLayout<Uniforms>.stride)

        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else { return }

        encoder.setRenderPipelineState(pipelineState)
        encoder.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
        encoder.setVertexBuffer(uniformBuffer, offset: 0, index: 1)
        encoder.setFragmentSamplerState(samplerState, index: 0)

        let totalVertices = vertices.count
        if totalVertices > 0 {
            encoder.setFragmentTexture(whiteTexture, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: totalVertices)
        }

        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private func buildVertices(in size: CGSize) {
        vertices.removeAll(keepingCapacity: true)
        guard size.width > 0, size.height > 0 else { return }

        let viewport = CGRect(origin: .zero, size: size)
        let layout = computeLayout(in: size)
        let bg = DesignSystem.Colors.background.nsColor.toFloat4()
        let surface = DesignSystem.Colors.surfaceBase.nsColor.toFloat4()
        let separator = DesignSystem.Colors.separator.nsColor.toFloat4()
        let accent = DesignSystem.Colors.primary.nsColor.toFloat4()
        let textPrimary = DesignSystem.Colors.textPrimary.nsColor.toFloat4()
        let textSecondary = DesignSystem.Colors.textSecondary.nsColor.toFloat4()

        appendQuad(rect: viewport, texRect: fullTexRect, color: bg, clipRect: viewport, to: &vertices)
        appendQuad(rect: layout.toolbar, texRect: fullTexRect, color: surface, clipRect: viewport, to: &vertices)
        appendQuad(rect: layout.sidebar, texRect: fullTexRect, color: surface, clipRect: viewport, to: &vertices)
        appendQuad(rect: layout.inspector, texRect: fullTexRect, color: surface, clipRect: viewport, to: &vertices)

        let toolbarLine = CGRect(x: layout.toolbar.minX, y: layout.toolbar.maxY - 1, width: layout.toolbar.width, height: 1)
        appendQuad(rect: toolbarLine, texRect: fullTexRect, color: separator, clipRect: viewport, to: &vertices)

        let sidebarLine = CGRect(x: layout.sidebar.maxX - 1, y: layout.sidebar.minY, width: 1, height: layout.sidebar.height)
        let inspectorLine = CGRect(x: layout.inspector.minX, y: layout.inspector.minY, width: 1, height: layout.inspector.height)
        appendQuad(rect: sidebarLine, texRect: fullTexRect, color: separator, clipRect: viewport, to: &vertices)
        appendQuad(rect: inspectorLine, texRect: fullTexRect, color: separator, clipRect: viewport, to: &vertices)

        let titleRect = CGRect(x: layout.toolbar.minX + 16, y: layout.toolbar.minY + 10, width: layout.toolbar.width - 32, height: 24)
        _ = appendText("Better Finder — Metal Shell", in: titleRect, clipRect: viewport, color: textPrimary, atlas: titleAtlas, to: &vertices)

        let sidebarLabel = CGRect(x: layout.sidebar.minX + 16, y: layout.sidebar.minY + 12, width: layout.sidebar.width - 32, height: 16)
        _ = appendText("SIDEBAR", in: sidebarLabel, clipRect: viewport, color: textSecondary, atlas: labelAtlas, to: &vertices)

        let inspectorLabel = CGRect(x: layout.inspector.minX + 16, y: layout.inspector.minY + 12, width: layout.inspector.width - 32, height: 16)
        _ = appendText("INSPECTOR", in: inspectorLabel, clipRect: viewport, color: textSecondary, atlas: labelAtlas, to: &vertices)

        let contentLabel = CGRect(x: layout.content.minX + 16, y: layout.content.minY + 12, width: layout.content.width - 32, height: 16)
        _ = appendText("CONTENT (Metal list goes here)", in: contentLabel, clipRect: viewport, color: accent, atlas: labelAtlas, to: &vertices)

        if !vertices.isEmpty {
            let count = min(vertices.count, vertexBuffer.length / MemoryLayout<Vertex>.stride)
            vertexBuffer.contents().copyMemory(from: vertices, byteCount: count * MemoryLayout<Vertex>.stride)
        }
    }

    private func computeLayout(in size: CGSize) -> Layout {
        let toolbarHeight: CGFloat = 46
        let sidebarWidth: CGFloat = DesignSystem.Layout.sidebarMinWidth
        let inspectorWidth: CGFloat = DesignSystem.Layout.inspectorMinWidth
        let toolbar = CGRect(x: 0, y: 0, width: size.width, height: toolbarHeight)
        let sidebar = CGRect(x: 0, y: toolbarHeight, width: sidebarWidth, height: size.height - toolbarHeight)
        let inspector = CGRect(x: size.width - inspectorWidth, y: toolbarHeight, width: inspectorWidth, height: size.height - toolbarHeight)
        let content = CGRect(
            x: sidebar.maxX,
            y: toolbarHeight,
            width: max(0, size.width - sidebarWidth - inspectorWidth),
            height: size.height - toolbarHeight
        )
        return Layout(toolbar: toolbar, sidebar: sidebar, inspector: inspector, content: content)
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

    private let fullTexRect = CGRect(x: 0, y: 0, width: 1, height: 1)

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

    private static func makePipeline(device: MTLDevice) -> MTLRenderPipelineState {
        let library = try? device.makeLibrary(source: shaderSource, options: nil)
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
