import XCTest
@testable import BetterFinderCore


final class DesignTests: XCTestCase {
    
    func testSpringPhysicsSubCriticallyDamped() {
        // Underdamped spring should overshoot
        var spring = Spring(value: 0, target: 1, config: Spring.Config(stiffness: 100, damping: 5))
        
        var reachedTarget = false
        var overshot = false
        
        for _ in 0..<100 {
            spring.update(delta: 0.016) // ~60fps
            if spring.value >= 1.0 {
                reachedTarget = true
            }
            if spring.value > 1.05 {
                overshot = true
            }
        }
        
        XCTAssertTrue(reachedTarget, "Spring should eventually reach target")
        XCTAssertTrue(overshot, "Underdamped spring should overshoot")
    }
    
    func testSpringCriticallyDamped() {
        // High damping should not overshoot
        var spring = Spring(value: 0, target: 1, config: Spring.Config(stiffness: 100, damping: 20))
        
        var reachedTarget = false
        var overshot = false
        
        for _ in 0..<200 {
            spring.update(delta: 0.016)
            if spring.value >= 0.99 {
                reachedTarget = true
            }
            if spring.value > 1.001 {
                overshot = true
            }
        }
        
        XCTAssertTrue(reachedTarget, "Spring should reach target")
        XCTAssertFalse(overshot, "Critically damped spring should not overshoot")
        XCTAssertEqual(spring.value, 1.0, accuracy: 0.001)
    }
    
    func testSpringSnapping() {
        var spring = Spring(value: 0.9995, target: 1.0, config: .defaultSpring)
        spring.velocity = 0.005
        
        spring.update(delta: 0.016)
        
        // Should snap to 1.0 because velocity is low and value is close
        XCTAssertEqual(spring.value, 1.0)
        XCTAssertEqual(spring.velocity, 0)
    }
    
    func testSpringConfigurations() {
        XCTAssertGreaterThan(Spring.Config.snappy.stiffness, Spring.Config.gentle.stiffness)
        XCTAssertGreaterThan(Spring.Config.snappy.damping, Spring.Config.gentle.damping)
    }
}
