import Foundation

struct Spring {
    var value: Float
    var target: Float
    var velocity: Float = 0
    var config: Config
    
    struct Config {
        /// The stiffness of the spring. Higher values mean the spring will move faster/snap harder.
        let stiffness: Float
        /// The damping ratio. 1.0 is critically damped (no overshoot). < 1.0 is underdamped (bouncy).
        let damping: Float
        
        static let defaultSpring = Config(stiffness: 150, damping: 15)
        static let gentle = Config(stiffness: 80, damping: 12)
        static let snappy = Config(stiffness: 250, damping: 20)
    }
    
    init(value: Float, target: Float, config: Config = .defaultSpring) {
        self.value = value
        self.target = target
        self.config = config
    }
    
    /// Updates the spring physics for a given time step.
    /// - Parameter delta: The time elapsed since the last update (in seconds).
    mutating func update(delta: Float) {
        // Semi-implicit Euler integration
        let displacement = value - target
        let acceleration = -config.stiffness * displacement - config.damping * velocity
        velocity += acceleration * delta
        value += velocity * delta
        
        // Snap to target if very close and slow to stop infinite micro-oscillations
        if abs(velocity) < 0.01 && abs(value - target) < 0.001 {
            value = target
            velocity = 0
        }
    }
}
