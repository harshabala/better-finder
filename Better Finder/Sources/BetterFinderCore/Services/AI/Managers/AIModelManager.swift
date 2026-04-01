import Foundation

public final class AIModelManager: @unchecked Sendable {
    
    public static let shared = AIModelManager()
    
    public let router: RequestRouter
    public let config: ModelConfiguration
    
    private init() {
        self.config = ModelConfiguration.load()
        let local = LocalModelRunner()
        let cloud = CloudModelClient(config: config)
        self.router = RequestRouter(local: local, cloud: cloud, config: config)
    }
}
