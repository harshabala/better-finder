import Foundation

struct FileListLayoutMetrics {
    let bounds: CGRect
    let showsPath: Bool
    let includeActions: Bool

    let iconFrame: CGRect
    let nameFrame: CGRect
    let dateFrame: CGRect
    let sizeFrame: CGRect
    let pathFrame: CGRect
    let actionsFrame: CGRect

    init(bounds: CGRect, showsPath: Bool, includeActions: Bool) {
        self.bounds = bounds
        self.showsPath = showsPath
        self.includeActions = includeActions

        let leftPadding: CGFloat = 10
        let rightPadding: CGFloat = 10
        let iconSize: CGFloat = DesignSystem.Layout.iconSizeMedium
        let iconSpacing: CGFloat = 8
        let columnSpacing: CGFloat = 12
        let dateWidth: CGFloat = 140
        let sizeWidth: CGFloat = 90
        let pathWidth: CGFloat = showsPath ? 220 : 0
        let actionsWidth: CGFloat = includeActions ? 80 : 0

        var currentX = leftPadding
        iconFrame = CGRect(x: currentX, y: (bounds.height - iconSize) / 2, width: iconSize, height: iconSize)
        currentX += iconSize + iconSpacing

        let flexibleWidth = bounds.width - currentX - rightPadding - dateWidth - sizeWidth - pathWidth - actionsWidth - (columnSpacing * CGFloat((showsPath ? 4 : 3) + (includeActions ? 1 : 0)))
        let nameWidth = max(100, flexibleWidth)
        nameFrame = CGRect(x: currentX, y: 0, width: nameWidth, height: bounds.height)
        currentX += nameWidth + columnSpacing

        if showsPath {
            pathFrame = CGRect(x: currentX, y: 0, width: pathWidth, height: bounds.height)
            currentX += pathWidth + columnSpacing
        } else {
            pathFrame = .zero
        }

        dateFrame = CGRect(x: currentX, y: 0, width: dateWidth, height: bounds.height)
        currentX += dateWidth + columnSpacing

        sizeFrame = CGRect(x: currentX, y: 0, width: sizeWidth, height: bounds.height)
        currentX += sizeWidth + columnSpacing

        if includeActions {
            actionsFrame = CGRect(x: bounds.width - rightPadding - actionsWidth, y: (bounds.height - 24) / 2, width: actionsWidth, height: 24)
        } else {
            actionsFrame = .zero
        }
    }
}
