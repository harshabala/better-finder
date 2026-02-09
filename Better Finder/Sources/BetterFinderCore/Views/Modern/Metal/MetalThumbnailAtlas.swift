import AppKit
import Metal

final class MetalThumbnailAtlas {
    struct ThumbnailInfo {
        let texRect: CGRect
        let size: CGSize
    }

    let texture: MTLTexture

    private enum BandKind {
        case small
        case large
    }

    private struct BandState {
        let originY: Int
        let cellSize: Int
        let columns: Int
        let rows: Int
        var nextSlot: Int = 0

        var capacity: Int { columns * rows }
    }

    private let atlasSize: Int
    private let scale: CGFloat
    private let padding: Int = 6
    private var data: Data
    private let context: CGContext
    private var cache: [String: ThumbnailInfo] = [:]
    private var smallBand: BandState
    private var largeBand: BandState

    init(device: MTLDevice, atlasSize: Int = 4096, scale: CGFloat = 2.0) {
        self.atlasSize = atlasSize
        self.scale = scale

        let bands = MetalThumbnailAtlas.makeBands(atlasSize: atlasSize, scale: scale)
        self.smallBand = bands.small
        self.largeBand = bands.large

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

    func thumbnailInfo(for key: String, image: NSImage, size: CGSize) -> ThumbnailInfo {
        if let cached = cache[key] {
            return cached
        }

        let pixelWidth = max(1, Int(ceil(size.width * scale)))
        let pixelHeight = max(1, Int(ceil(size.height * scale)))
        let minSlotWidth = pixelWidth + padding * 2
        let minSlotHeight = pixelHeight + padding * 2

        let preferredBand = bandKind(for: pixelWidth, pixelHeight: pixelHeight)
        guard let slot = reserveSlot(preferred: preferredBand, minWidth: minSlotWidth, minHeight: minSlotHeight) else {
            resetAtlas()
            guard let resetSlot = reserveSlot(preferred: preferredBand, minWidth: minSlotWidth, minHeight: minSlotHeight) else {
                // Atlas too small for this thumbnail size class. Keep rendering path alive.
                let fallback = ThumbnailInfo(
                    texRect: CGRect(x: 0, y: 0, width: 1.0 / CGFloat(atlasSize), height: 1.0 / CGFloat(atlasSize)),
                    size: size
                )
                cache[key] = fallback
                return fallback
            }
            let info = drawAndUpload(image: image, size: size, pixelWidth: pixelWidth, pixelHeight: pixelHeight, slot: resetSlot)
            cache[key] = info
            return info
        }

        let info = drawAndUpload(image: image, size: size, pixelWidth: pixelWidth, pixelHeight: pixelHeight, slot: slot)
        cache[key] = info
        return info
    }

    func reset() {
        resetAtlas()
    }

    private func drawAndUpload(
        image: NSImage,
        size: CGSize,
        pixelWidth: Int,
        pixelHeight: Int,
        slot: CGRect
    ) -> ThumbnailInfo {
        let cellX = Int(slot.minX)
        let cellY = Int(slot.minY)
        let cellW = Int(slot.width)
        let cellH = Int(slot.height)

        let drawX = cellX + max(0, (cellW - pixelWidth) / 2)
        let drawY = cellY + max(0, (cellH - pixelHeight) / 2)
        let drawRect = CGRect(
            x: CGFloat(drawX),
            y: CGFloat(drawY),
            width: CGFloat(pixelWidth),
            height: CGFloat(pixelHeight)
        )

        context.saveGState()
        context.setFillColor(NSColor.clear.cgColor)
        context.fill(CGRect(x: cellX, y: cellY, width: cellW, height: cellH))
        let nsGraphics = NSGraphicsContext(cgContext: context, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsGraphics
        image.draw(in: drawRect)
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()

        let bytesPerRow = atlasSize * 4
        let offset = (cellY * bytesPerRow) + cellX * 4
        data.withUnsafeBytes { ptr in
            guard let base = ptr.baseAddress else { return }
            let region = MTLRegionMake2D(cellX, cellY, cellW, cellH)
            texture.replace(region: region, mipmapLevel: 0, withBytes: base.advanced(by: offset), bytesPerRow: bytesPerRow)
        }

        let texRect = CGRect(
            x: CGFloat(drawX) / CGFloat(atlasSize),
            y: CGFloat(drawY) / CGFloat(atlasSize),
            width: CGFloat(pixelWidth) / CGFloat(atlasSize),
            height: CGFloat(pixelHeight) / CGFloat(atlasSize)
        )
        return ThumbnailInfo(texRect: texRect, size: size)
    }

    private func bandKind(for pixelWidth: Int, pixelHeight: Int) -> BandKind {
        let longestEdge = max(pixelWidth, pixelHeight)
        return longestEdge <= smallBand.cellSize - padding * 2 ? .small : .large
    }

    private func reserveSlot(preferred: BandKind, minWidth: Int, minHeight: Int) -> CGRect? {
        if let slot = reserveSlot(in: preferred, minWidth: minWidth, minHeight: minHeight) {
            return slot
        }
        let fallback: BandKind = preferred == .small ? .large : .small
        return reserveSlot(in: fallback, minWidth: minWidth, minHeight: minHeight)
    }

    private func reserveSlot(in kind: BandKind, minWidth: Int, minHeight: Int) -> CGRect? {
        var band = (kind == .small) ? smallBand : largeBand
        guard minWidth <= band.cellSize, minHeight <= band.cellSize else { return nil }
        guard band.nextSlot < band.capacity else { return nil }

        let slot = band.nextSlot
        band.nextSlot += 1
        if kind == .small {
            smallBand = band
        } else {
            largeBand = band
        }

        let row = slot / band.columns
        let col = slot % band.columns
        let x = col * band.cellSize
        let y = band.originY + row * band.cellSize
        return CGRect(x: x, y: y, width: band.cellSize, height: band.cellSize)
    }

    private func resetAtlas() {
        cache.removeAll()
        smallBand.nextSlot = 0
        largeBand.nextSlot = 0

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

    private static func makeBands(atlasSize: Int, scale: CGFloat) -> (small: BandState, large: BandState) {
        let smallCell = max(72, Int(ceil(32 * scale)) + 12)
        let largeCell = max(208, Int(ceil(96 * scale)) + 28)

        let reservedLargeHeight = max(largeCell, atlasSize / 3)
        let initialLargeRows = max(1, reservedLargeHeight / largeCell)
        let largeHeight = max(largeCell, initialLargeRows * largeCell)

        let smallHeight = max(smallCell, atlasSize - largeHeight)
        let smallRows = max(1, smallHeight / smallCell)
        let normalizedSmallHeight = smallRows * smallCell

        let largeOrigin = normalizedSmallHeight
        let remaining = max(largeCell, atlasSize - largeOrigin)
        let largeRows = max(1, remaining / largeCell)

        let smallColumns = max(1, atlasSize / smallCell)
        let largeColumns = max(1, atlasSize / largeCell)

        let smallBand = BandState(
            originY: 0,
            cellSize: smallCell,
            columns: smallColumns,
            rows: smallRows
        )
        let largeBand = BandState(
            originY: largeOrigin,
            cellSize: largeCell,
            columns: largeColumns,
            rows: largeRows
        )
        return (smallBand, largeBand)
    }
}
