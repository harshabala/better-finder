import Foundation

public final class RequestRouter: @unchecked Sendable {
    
    private let local: LocalModelRunner
    private let cloud: CloudModelClient
    private let config: ModelConfiguration
    
    public init(local: LocalModelRunner, cloud: CloudModelClient, config: ModelConfiguration) {
        self.local = local
        self.cloud = cloud
        self.config = config
    }
    
    public func route(for task: AITaskType) async -> AIModel {
        switch task {
        case .embedding:
            return local
            
        case .fastLocal:
            if await local.isAvailable {
                return local
            }
            return cloud
            
        case .bestQuality:
            if config.preference == .localOnly {
                return local
            }
            if config.preference == .cloudOnly {
                return cloud
            }
            if await cloud.isAvailable && config.preferCloudForQuality {
                return cloud
            }
            return local
        }
    }
}
