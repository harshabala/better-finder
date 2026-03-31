import Foundation

protocol BonjourBrowserDelegate: AnyObject {
    func bonjourBrowser(_ browser: BonjourBrowser, didDiscover service: NetService)
    func bonjourBrowser(_ browser: BonjourBrowser, didRemove service: NetService)
    func bonjourBrowser(_ browser: BonjourBrowser, didFail error: Error)
}

class BonjourBrowser: NSObject {
    
    weak var delegate: BonjourBrowserDelegate?
    
    private var netBrowsers: [NetServiceBrowser] = []
    private var services: [NetService] = []
    
    private let serviceTypes: [(type: String, name: String)] = [
        ("_smb._tcp.", "SMB"),
        ("_afp._tcp.", "AFP"),
        ("_nfs._tcp.", "NFS")
    ]
    
    override init() {
        super.init()
    }
    
    func startBrowsing() {
        stopBrowsing()
        
        for (serviceType, _) in serviceTypes {
            let browser = NetServiceBrowser()
            browser.delegate = self
            browser.searchForServices(ofType: serviceType, inDomain: "local.")
            netBrowsers.append(browser)
        }
    }
    
    func stopBrowsing() {
        for browser in netBrowsers {
            browser.stop()
        }
        netBrowsers.removeAll()
        services.removeAll()
    }
    
    func resolve(_ service: NetService, timeout: TimeInterval = 10.0) {
        service.delegate = self
        service.resolve(withTimeout: timeout)
    }
}

extension BonjourBrowser: NetServiceBrowserDelegate {
    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        services.append(service)
        delegate?.bonjourBrowser(self, didDiscover: service)
    }
    
    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        if let index = services.firstIndex(of: service) {
            services.remove(at: index)
        }
        delegate?.bonjourBrowser(self, didRemove: service)
    }
    
    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        let error = NSError(domain: "BonjourBrowser", code: -1, userInfo: errorDict as [String: Any])
        delegate?.bonjourBrowser(self, didFail: error)
    }
}

extension BonjourBrowser: NetServiceDelegate {
    func netServiceDidResolveAddress(_ sender: NetService) {
        if let addresses = sender.addresses, !addresses.isEmpty {
            delegate?.bonjourBrowser(self, didDiscover: sender)
        }
    }
    
    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        let error = NSError(domain: "BonjourBrowser", code: -2, userInfo: errorDict as [String: Any])
        delegate?.bonjourBrowser(self, didFail: error)
    }
}
