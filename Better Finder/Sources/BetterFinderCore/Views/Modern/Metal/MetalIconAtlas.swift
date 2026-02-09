import AppKit
import Metal

final class MetalIconAtlas {
    struct IconInfo {
        let texRect: CGRect
        let size: CGSize
    }

    let texture: MTLTexture

    private let atlasSize: Int
    private let scale: CGFloat
    private var data: Data
    private let context: CGContext
    private var cursorX: Int = 0
    private var cursorY: Int = 0
    private var rowHeight: Int = 0
    private let padding: Int = 4

    private var cache: [String: IconInfo] = [:]

    init(device: MTLDevice, atlasSize: Int = 2048, scale: CGFloat = 2.0) {
        self.atlasSize = atlasSize
        self.scale = scale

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
    }

    func iconInfo(for key: String, image: NSImage, size: CGSize) -> IconInfo {
        if let cached = cache[key] {
            return cached
        }

        let pixelWidth = Int(ceil(size.width * scale)) + padding * 2
        let pixelHeight = Int(ceil(size.height * scale)) + padding * 2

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

        let drawRect = CGRect(
            x: CGFloat(atlasX),
            y: CGFloat(atlasY),
            width: size.width * scale,
            height: size.height * scale
        )

        context.saveGState()
        context.setFillColor(NSColor.clear.cgColor)
        context.fill(CGRect(x: atlasX, y: atlasY, width: pixelWidth, height: pixelHeight))
        let nsGraphics = NSGraphicsContext(cgContext: context, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsGraphics
        image.draw(in: drawRect)
        NSGraphicsContext.restoreGraphicsState()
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

        let info = IconInfo(texRect: texRect, size: size)
        cache[key] = info
        return info
    }

    private func resetAtlas() {
        cache.removeAll()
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
