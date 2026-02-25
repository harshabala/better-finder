import AppKit

public struct DesignSystem {
    
    // MARK: - Colors (Semantic)
    public enum Colors {
        // Backgrounds
        public static let background = ColorToken(light: 0xF7F6F3, dark: 0x0B0C0E)
        public static let surfaceBase = ColorToken(light: 0xFFFFFF, dark: 0x14161A)
        public static let surfaceHover = ColorToken(light: 0xF1F0EE, dark: 0x1B1E24)
        public static let surfaceActive = ColorToken(light: 0xEBEAE7, dark: 0x232730)
        
        // Text
        public static let textPrimary = ColorToken(light: 0x37352F, dark: 0xF2F4F7)
        public static let textSecondary = ColorToken(light: 0x787774, dark: 0xA0A7B4)
        public static let textTertiary = ColorToken(light: 0x9B9A97, dark: 0x7A828F)
        
        // Accents
        public static let primary = ColorToken(light: 0x5E6AD2, dark: 0x6F7AE0)
        public static let selection = ColorToken(light: 0xEDECE9, dark: 0x2A2E36) // Subtle neutral
        
        public static let separator = ColorToken(light: 0xE9E9E7, dark: 0x2A2E36)
    }
    
    // MARK: - Typography (Inter/System)
    public enum Typography {
        public static let display = FontToken(size: 22, weight: .bold, preferredName: "Inter")
        public static let headingLarge = FontToken(size: 18, weight: .semibold, preferredName: "Inter")
        public static let headingMedium = FontToken(size: 15, weight: .semibold, preferredName: "Inter")
        
        public static let bodyLarge = FontToken(size: 14, weight: .regular, preferredName: "Inter")
        public static let bodyMedium = FontToken(size: 13, weight: .regular, preferredName: "Inter")
        public static let bodySmall = FontToken(size: 12, weight: .regular, preferredName: "Inter")
        
        public static let labelMedium = FontToken(size: 11, weight: .medium, preferredName: "Inter")
        public static let labelSmall = FontToken(size: 10, weight: .medium, preferredName: "Inter")
        
        public static let captionMedium = FontToken(size: 11, weight: .regular, preferredName: "Inter")
    }
    
    // MARK: - Layout & Spacing
    public enum Layout {
        public static let rowHeight: CGFloat = 30
        public static let sidebarRowHeight: CGFloat = 30
        public static let pathBarHeight: CGFloat = 34
        
        public static let iconSizeSmall: CGFloat = 16
        public static let iconSizeMedium: CGFloat = 20 // Standard file icon
        public static let iconSizeLarge: CGFloat = 32
        
        public static let sidebarMinWidth: CGFloat = 200
        public static let sidebarMaxWidth: CGFloat = 300
        
        public static let inspectorMinWidth: CGFloat = 250
        public static let inspectorMaxWidth: CGFloat = 400
        
        public static let gridItemSize = CGSize(width: 140, height: 168)
    }
    
    public enum Spacing {
        public static let xxs: CGFloat = 2
        public static let xs: CGFloat = 4
        public static let sm: CGFloat = 8
        public static let md: CGFloat = 12
        public static let lg: CGFloat = 16
        public static let xl: CGFloat = 24
    }
    
    public enum Radius {
        public static let sm: CGFloat = 4
        public static let md: CGFloat = 6
        public static let lg: CGFloat = 8
        public static let xl: CGFloat = 12
    }
    
    // MARK: - Animation
    public enum Animation {
        public static let fast: TimeInterval = 0.12
        public static let medium: TimeInterval = 0.20
        public static let slow: TimeInterval = 0.30
        
        public static let easeOut = CAMediaTimingFunction(name: .easeOut)
        public static let spring = CAMediaTimingFunction(controlPoints: 0.25, 0.8, 0.25, 1.0)
    }
}

// MARK: - Helpers
public struct ColorToken {
    let light: Int
    let dark: Int
    
    public var nsColor: NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? hex(dark) : hex(light)
        }
    }
    
    private func hex(_ hex: Int) -> NSColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        return NSColor(red: r, green: g, blue: b, alpha: 1.0)
    }
}

public struct FontToken {
    let size: CGFloat
    let weight: NSFont.Weight
    let preferredName: String?
    
    public var nsFont: NSFont {
        if let preferredName, let preferred = NSFont(name: preferredName, size: size) {
            return preferred
        }
        return NSFont.systemFont(ofSize: size, weight: weight)
    }
}
// MARK: - Utilities
public extension NSColor {
    func toFloat4() -> SIMD4<Float> {
        let color = usingColorSpace(.deviceRGB) ?? self
        return SIMD4<Float>(Float(color.redComponent), Float(color.greenComponent), Float(color.blueComponent), Float(color.alphaComponent))
    }
}
