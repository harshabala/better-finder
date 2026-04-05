import AppKit

public struct DesignSystem {
    
    // MARK: - Reduced Motion
    public static func prefersReducedMotion() -> Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    
    // MARK: - Colors (System)
    public enum Colors {
        // Backgrounds
        public static let background: NSColor = .windowBackgroundColor
        public static let surfaceBase: NSColor = .controlBackgroundColor
        public static let surfaceHover: NSColor = .unemphasizedSelectedContentBackgroundColor
        public static let surfaceActive: NSColor = .selectedContentBackgroundColor
        
        // Text
        public static let textPrimary: NSColor = .labelColor
        public static let textSecondary: NSColor = .secondaryLabelColor
        public static let textTertiary: NSColor = .tertiaryLabelColor
        
        // Accents
        public static let primary: NSColor = .controlAccentColor
        public static let selection: NSColor = .selectedContentBackgroundColor
        
        public static let separator: NSColor = .separatorColor
    }
    
    // MARK: - Typography (System)
    // Follows Apple's macOS type scale: Large Title 26/Bold, Title1 22/Regular,
    // Title2 17/Regular, Title3 15/Semibold, Body 13/Regular
    public enum Typography {
        public static let display: NSFont = .systemFont(ofSize: 26, weight: .bold)
        public static let headingLarge: NSFont = .systemFont(ofSize: 22, weight: .regular)
        public static let headingMedium: NSFont = .systemFont(ofSize: 17, weight: .regular)
        public static let headingSmall: NSFont = .systemFont(ofSize: 15, weight: .semibold)

        public static let bodyLarge: NSFont = .systemFont(ofSize: 14, weight: .regular)
        public static let bodyMedium: NSFont = .systemFont(ofSize: 13, weight: .regular)
        public static let bodySmall: NSFont = .systemFont(ofSize: 12, weight: .regular)
        
        public static let labelMedium: NSFont = .systemFont(ofSize: 11, weight: .medium)
        public static let labelSmall: NSFont = .systemFont(ofSize: 10, weight: .medium)
        
        public static let captionMedium: NSFont = .systemFont(ofSize: 11, weight: .regular)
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

// MARK: - Utilities
public extension NSColor {
    func toFloat4() -> SIMD4<Float> {
        let color = usingColorSpace(.deviceRGB) ?? self
        return SIMD4<Float>(Float(color.redComponent), Float(color.greenComponent), Float(color.blueComponent), Float(color.alphaComponent))
    }
}
