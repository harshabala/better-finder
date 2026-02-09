import Foundation
import Combine

public class AppState: ObservableObject {
    public static let shared = AppState()
    
    @Published public var isPrivateMode: Bool = false
    
    private init() {}
    
    public func togglePrivateMode() {
        isPrivateMode.toggle()
    }
}

extension Notification.Name {
    static let favoritesDidChange = Notification.Name("FavoritesDidChange")
    static let flattenedRootsDidChange = Notification.Name("FlattenedRootsDidChange")
}
