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
        // Trackpads and Magic Mouse use precise deltas and handle their own momentum (phases)
        if event.hasPreciseScrollingDeltas {
            let delta = event.scrollingDeltaY
            applyDelta(-delta)
            
            // Check phases to know when user interaction actually ends
            if event.phase == .began || event.phase == .changed {
                isUserInteracting = true
            } else if event.phase == .ended || event.phase == .cancelled {
                isUserInteracting = false
            }
            // If in momentumPhase, system is driving. We set velocity to 0 to avoid interference.
            velocity = 0
        } else {
            // Traditional Mouse Wheel (discrete clicks)
            // Apply immediate movement for responsivness
            let scale: CGFloat = 10.0 // Multiplier for mouse wheel
            let delta = event.scrollingDeltaY * scale
            applyDelta(-delta)
            
            // Add custom momentum for "fling" effect
            // We use a simpler impulse model here
            let impulse = -delta * 50.0 
            // Blend new impulse with existing velocity (with some decay)
            velocity = (velocity * 0.5) + impulse
            
            isUserInteracting = false // Mice don't have "active" states like trackpads
        }
        
        lastInputTime = CACurrentMediaTime()
    }

    func step(_ dt: CFTimeInterval) {
        // If system is driving precise scrolling, we don't apply our physics
        if isUserInteracting {
            velocity = 0
            return
        }

        // Apply friction/decay to velocity
        if abs(velocity) < 0.1 {
            velocity = 0
            snapToRow(dt: dt)
            return
        }

        let deltaOffset = velocity * CGFloat(dt)
        applyDelta(deltaOffset)

        let decay: CGFloat = 0.92 // Slipperiness factor
        let decayFactor = pow(decay, CGFloat(dt * 60.0))
        velocity *= decayFactor

        // Snap when slow enough
        if abs(velocity) < 20 {
             // Stronger snap when stopping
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
        
        // Rubber banding could be added here (allowing < 0 or > maxOffset with resistance)
        // For now, rigid clamping
        let next = min(max(offset + delta, 0), maxOffset)
        offset = next
        onOffsetChanged?(next)
    }

    private func snapToRow(dt: CFTimeInterval) {
        guard let rowHeight = rowHeightProvider?(), rowHeight > 0 else { return }
        let target = (offset / rowHeight).rounded() * rowHeight
        let diff = target - offset
        if abs(diff) < 0.5 { return }
        
        // Gentle snap
        let snapSpeed: CGFloat = 8.0
        let step = diff * min(1.0, CGFloat(dt) * snapSpeed)
        applyDelta(step)
    }
}
