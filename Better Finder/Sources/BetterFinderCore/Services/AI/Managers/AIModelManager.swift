import Foundation

public final class AIModelManager: @unchecked Sendable {
    
    @available(*, deprecated, message: "Use dependency injection or ServiceLocator.resolve(AIModelManager.self) instead")
    public static let shared = AIModelManager()
    
    public let router: RequestRouter
    public let config: ModelConfiguration
    
    public init() {
        self.config = ModelConfiguration.load()
        let local = LocalModelRunner()
        let cloud = CloudModelClient(config: config)
        self.router = RequestRouter(local: local, cloud: cloud, config: config)
    }
    
    public init(router: RequestRouter, config: ModelConfiguration) {
        self.router = router
        self.config = config
    }
}
