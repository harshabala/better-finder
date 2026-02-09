import AppKit

final class MetalListScrollController {
    var contentHeight: CGFloat = 0
    var viewportHeight: CGFloat = 0
    var rowHeightProvider: (() -> CGFloat)?
    var onOffsetChanged: ((CGFloat) -> Void)?

    private(set) var offset: CGFloat = 0
    private var velocity: CGFloat = 0
    private var lastInputTime: CFTimeInterval = 0
    private var isUserInteracting = false

    func handleScrollWheel(_ event: NSEvent) {
        let precise = event.hasPreciseScrollingDeltas
        let scale: CGFloat = precise ? 1.0 : 12.0
        let delta = event.scrollingDeltaY * scale

        let impulse = -delta * (precise ? 50.0 : 90.0)
        velocity += impulse
        isUserInteracting = true
        lastInputTime = CACurrentMediaTime()

        applyDelta(-delta)
    }

    func step(_ dt: CFTimeInterval) {
        let now = CACurrentMediaTime()
        if now - lastInputTime > 0.15 {
            isUserInteracting = false
        }

        if abs(velocity) < 0.05 {
            velocity = 0
            if !isUserInteracting {
                snapToRow(dt: dt)
            }
            return
        }

        let deltaOffset = velocity * CGFloat(dt)
        applyDelta(deltaOffset)

        let decay: CGFloat = isUserInteracting ? 0.75 : 0.88
        let decayFactor = pow(decay, CGFloat(dt * 60.0))
        velocity *= decayFactor

        if !isUserInteracting && abs(velocity) < 8 {
            snapToRow(dt: dt)
        }
    }

    func clampOffset() {
        let maxOffset = max(0, contentHeight - viewportHeight)
        if offset > maxOffset {
            offset = maxOffset
            onOffsetChanged?(offset)
        } else if offset < 0 {
            offset = 0
            onOffsetChanged?(offset)
        }
    }

    private func applyDelta(_ delta: CGFloat) {
        let maxOffset = max(0, contentHeight - viewportHeight)
        let next = min(max(offset + delta, 0), maxOffset)
        offset = next
        onOffsetChanged?(next)
    }

    private func snapToRow(dt: CFTimeInterval) {
        guard let rowHeight = rowHeightProvider?(), rowHeight > 0 else { return }
        let target = (offset / rowHeight).rounded() * rowHeight
        let diff = target - offset
        if abs(diff) < 0.5 { return }
        let snapSpeed: CGFloat = 12.0
        let step = diff * min(1.0, CGFloat(dt) * snapSpeed)
        applyDelta(step)
    }
}
