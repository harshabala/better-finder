import Foundation

final class ServiceLocator {
    static let shared = ServiceLocator()
    
    private var services: [ObjectIdentifier: Any] = [:]
    private let lock = NSLock()
    
    private init() {}
    
    func register<T>(_ service: T) {
        lock.lock()
        defer { lock.unlock() }
        services[ObjectIdentifier(T.self)] = service
    }
    
    func register<T>(_ service: T, for type: T.Type) {
        lock.lock()
        defer { lock.unlock() }
        services[ObjectIdentifier(T.self)] = service
    }
    
    func resolve<T>(_ type: T.Type) -> T? {
        lock.lock()
        defer { lock.unlock() }
        return services[ObjectIdentifier(T.self)] as? T
    }
    
    func resolve<T>(_ type: T.Type, default: T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return services[ObjectIdentifier(T.self)] as? T ?? `default`
    }
    
    func clear() {
        lock.lock()
        defer { lock.unlock() }
        services.removeAll()
    }

    static func bootstrap() {
        // Services register themselves or are lazily initialized when used.
        // Direct .shared access here is removed to avoid compiler deprecation warnings.
    }
}
