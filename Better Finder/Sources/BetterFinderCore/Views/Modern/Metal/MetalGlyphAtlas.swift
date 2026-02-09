import AppKit
import Metal
import CoreText

final class MetalGlyphAtlas {
    struct GlyphInfo {
        let texRect: CGRect
        let bbox: CGRect
        let advance: CGFloat
    }

    let texture: MTLTexture
    let ascent: CGFloat
    let descent: CGFloat
    let lineHeight: CGFloat

    private let device: MTLDevice
    private let atlasSize: Int
    private let scale: CGFloat
    private let layoutFont: CTFont
    private let atlasFont: CTFont
    private var glyphs: [CGGlyph: GlyphInfo] = [:]
    private var glyphCache: [String: [CGGlyph]] = [:]
    private var widthCache: [String: CGFloat] = [:]

    private var data: Data
    private let context: CGContext
    private var cursorX: Int = 0
    private var cursorY: Int = 0
    private var rowHeight: Int = 0
    private let padding: Int = 2

    private var ellipsisGlyphs: [CGGlyph]
    private var ellipsisWidth: CGFloat

    init(device: MTLDevice, font: NSFont, atlasSize: Int = 2048, scale: CGFloat = 2.0) {
        self.device = device
        self.atlasSize = atlasSize
        self.scale = scale
        self.layoutFont = CTFontCreateWithName(font.fontName as CFString, font.pointSize, nil)
        self.atlasFont = CTFontCreateWithName(font.fontName as CFString, font.pointSize * scale, nil)
        self.ascent = CTFontGetAscent(layoutFont)
        self.descent = CTFontGetDescent(layoutFont)
        self.lineHeight = ascent + descent

        let bytesPerRow = atlasSize * 4
        self.data = Data(count: bytesPerRow * atlasSize)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        self.context = CGContext(
            data: data.withUnsafeMutableBytes { $0.baseAddress },
            width: atlasSize,
            height: atlasSize,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )!
        // Flip to top-left origin.
        context.translateBy(x: 0, y: CGFloat(atlasSize))
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(NSColor.clear.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: atlasSize, height: atlasSize))

        let textureDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: atlasSize,
            height: atlasSize,
            mipmapped: false
        )
        textureDesc.usage = [.shaderRead]
        textureDesc.storageMode = .shared
        self.texture = device.makeTexture(descriptor: textureDesc)!
        texture.replace(
            region: MTLRegionMake2D(0, 0, atlasSize, atlasSize),
            mipmapLevel: 0,
            withBytes: data.withUnsafeBytes { $0.baseAddress! },
            bytesPerRow: bytesPerRow
        )

        self.ellipsisGlyphs = []
        self.ellipsisWidth = 0
        let glyphs = self.glyphs(for: "…")
        var width: CGFloat = 0
        for glyph in glyphs {
            width += self.glyphInfo(for: glyph).advance
        }
        self.ellipsisGlyphs = glyphs
        self.ellipsisWidth = width
    }

    func glyphInfo(for glyph: CGGlyph) -> GlyphInfo {
        if let info = glyphs[glyph] {
            return info
        }

        var g = glyph
        let bbox = CTFontGetBoundingRectsForGlyphs(layoutFont, .default, &g, nil, 1)
        var advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(layoutFont, .default, &g, &advance, 1)

        if bbox.isNull || bbox.isEmpty {
            let info = GlyphInfo(texRect: .zero, bbox: .zero, advance: advance.width)
            glyphs[glyph] = info
            return info
        }

        let pixelWidth = Int(ceil(bbox.width * scale)) + padding * 2
        let pixelHeight = Int(ceil(bbox.height * scale)) + padding * 2

        if cursorX + pixelWidth >= atlasSize {
            cursorX = 0
            cursorY += rowHeight + padding
            rowHeight = 0
        }
        if cursorY + pixelHeight >= atlasSize {
            resetAtlas()
        }

        let atlasX = cursorX + padding
        let atlasY = cursorY + padding
        cursorX += pixelWidth + padding
        rowHeight = max(rowHeight, pixelHeight)

        let baselineX = CGFloat(atlasX) - bbox.origin.x * scale
        let baselineY = CGFloat(atlasY) + bbox.maxY * scale

        context.saveGState()
        context.setFillColor(NSColor.clear.cgColor)
        context.fill(CGRect(x: atlasX, y: atlasY, width: pixelWidth, height: pixelHeight))
        context.setFillColor(NSColor.white.cgColor)
        CTFontDrawGlyphs(atlasFont, &g, [CGPoint(x: baselineX, y: baselineY)], 1, context)
        context.restoreGState()

        let bytesPerRow = atlasSize * 4
        let offset = (atlasY * bytesPerRow) + atlasX * 4
        data.withUnsafeBytes { ptr in
            guard let base = ptr.baseAddress else { return }
            let region = MTLRegionMake2D(atlasX, atlasY, pixelWidth, pixelHeight)
            texture.replace(region: region, mipmapLevel: 0, withBytes: base.advanced(by: offset), bytesPerRow: bytesPerRow)
        }

        let texRect = CGRect(
            x: CGFloat(atlasX) / CGFloat(atlasSize),
            y: CGFloat(atlasY) / CGFloat(atlasSize),
            width: CGFloat(pixelWidth) / CGFloat(atlasSize),
            height: CGFloat(pixelHeight) / CGFloat(atlasSize)
        )

        let info = GlyphInfo(texRect: texRect, bbox: bbox, advance: advance.width)
        glyphs[glyph] = info
        return info
    }

    func glyphs(for text: String) -> [CGGlyph] {
        if let cached = glyphCache[text] {
            return cached
        }
        let utf16 = Array(text.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: utf16.count)
        CTFontGetGlyphsForCharacters(layoutFont, utf16, &glyphs, utf16.count)
        glyphCache[text] = glyphs
        return glyphs
    }

    func measureWidth(_ text: String) -> CGFloat {
        if let cached = widthCache[text] {
            return cached
        }
        let glyphs = glyphs(for: text)
        var width: CGFloat = 0
        for glyph in glyphs {
            width += glyphInfo(for: glyph).advance
        }
        widthCache[text] = width
        return width
    }

    func getEllipsisGlyphs() -> [CGGlyph] {
        return ellipsisGlyphs
    }

    func getEllipsisWidth() -> CGFloat {
        return ellipsisWidth
    }

    private func resetAtlas() {
        glyphs.removeAll()
        glyphCache.removeAll()
        widthCache.removeAll()
        cursorX = 0
        cursorY = 0
        rowHeight = 0

        context.saveGState()
        context.setFillColor(NSColor.clear.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: atlasSize, height: atlasSize))
        context.restoreGState()

        let bytesPerRow = atlasSize * 4
        texture.replace(
            region: MTLRegionMake2D(0, 0, atlasSize, atlasSize),
            mipmapLevel: 0,
            withBytes: data.withUnsafeBytes { $0.baseAddress! },
            bytesPerRow: bytesPerRow
        )
    }
}
