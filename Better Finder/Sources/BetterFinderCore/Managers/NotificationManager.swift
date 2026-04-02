import Foundation

final class NotificationManager {
    static let shared = NotificationManager()
    
    private var observers: [NSObjectProtocol] = []
    
    private init() {}
    
    @discardableResult
    func add(forName name: Notification.Name, object: Any? = nil, queue: OperationQueue? = .main, using handler: @escaping (Notification) -> Void) -> NSObjectProtocol {
        let token = NotificationCenter.default.addObserver(forName: name, object: object, queue: queue, using: handler)
        observers.append(token)
        return token
    }
    
    func removeAll() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
    }
    
    deinit {
        removeAll()
    }
}
