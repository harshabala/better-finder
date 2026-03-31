import Foundation
import NetFS

enum NetFSError: Error, LocalizedError {
    case mountFailed(String)
    case authenticationRequired
    case connectionFailed
    
    var errorDescription: String? {
        switch self {
        case .mountFailed(let message):
            return "Mount failed: \(message)"
        case .authenticationRequired:
            return "Authentication required"
        case .connectionFailed:
            return "Connection to server failed"
        }
    }
}

@_silgen_name("NetFSMountURLSync")
func netFSMountURLSync(
    _ serverURL: CFURL,
    _ mountPath: CFURL,
    _ user: CFString?,
    _ passwd: CFString?,
    _ openOptions: CFMutableDictionary?,
    _ mountOptions: CFMutableDictionary?
) -> Int32

class NetFSManager {
    
    static let shared = NetFSManager()
    
    private init() {}
    
    func mount(serverURL: URL, completion: @escaping (Result<URL, NetFSError>) -> Void) {
        mount(serverURL: serverURL, username: nil, password: nil, completion: completion)
    }
    
    func mount(serverURL: URL, username: String?, password: String?, completion: @escaping (Result<URL, NetFSError>) -> Void) {
        
        let mountPoint = URL(fileURLWithPath: "/Volumes/\(serverURL.host ?? "remote")")
        
        try? FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        
        DispatchQueue.global(qos: .userInitiated).async {
            let openOptions = NSMutableDictionary()
            openOptions[kNetFSAllowSubMountsKey as String] = true
            
            let result = netFSMountURLSync(
                serverURL as CFURL,
                mountPoint as CFURL,
                username as CFString?,
                password as CFString?,
                openOptions,
                nil
            )
            
            DispatchQueue.main.async {
                if result == 0 {
                    completion(.success(mountPoint))
                } else if result == 13 {
                    completion(.failure(.authenticationRequired))
                } else {
                    completion(.failure(.mountFailed("Error code: \(result)")))
                }
            }
        }
    }
    
    func unmount(volumeURL: URL) {
        try? FileManager.default.unmountVolume(at: volumeURL, options: [], completionHandler: { _ in })
    }
}
