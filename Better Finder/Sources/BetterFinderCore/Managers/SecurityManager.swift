import Foundation
import LocalAuthentication
import Security
import AppKit

class SecurityManager {
    static let shared = SecurityManager()
    
    private init() {}
    
    // MARK: - Touch ID
    
    func authenticateUser(reason: String, completion: @escaping (Bool, Error?) -> Void) {
        let context = LAContext()
        var error: NSError?
        
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { success, authError in
                DispatchQueue.main.async {
                    completion(success, authError)
                }
            }
        } else {
            // Biometrics not available
            DispatchQueue.main.async {
                completion(false, error)
            }
        }
    }
    
    // MARK: - Integration
    
    func createEncryptedFolder(at url: URL, name: String, password: String, useTouchID: Bool, completion: @escaping (Bool) -> Void) {
        let dmgPath = url.appendingPathComponent(name).appendingPathExtension("dmg").path
        
        // Command to create encrypted sparse bundle
        // Note: Using 'hdiutil' via Process
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = [
            "create",
            "-size", "100m", // Start small, expandable
            "-encryption", "AES-128",
            "-volname", name,
            "-fs", "APFS",
            "-type", "SPARSE",
            "-stdinpass",
            dmgPath
        ]
        let pipe = Pipe()
        process.standardInput = pipe
        
        do {
            try process.run()
            if let data = (password + "\n").data(using: .utf8) {
                pipe.fileHandleForWriting.write(data)
            }
            pipe.fileHandleForWriting.closeFile()
            process.waitUntilExit()
            
            if process.terminationStatus == 0 {
                // Success
                if useTouchID {
                    savePasswordToKeychain(account: dmgPath, password: password)
                }
                completion(true)
            } else {
                print("hdiutil failed")
                completion(false)
            }
        } catch {
            print("Process failed: \(error)")
            completion(false)
        }
    }
    
    func secureUnlock(dmgURL: URL) {
        // Check keychain
        if let password = getPasswordFromKeychain(account: dmgURL.path) {
            
            authenticateUser(reason: "Unlock Secure Folder") { success, _ in
                if success {
                    self.mountDMG(url: dmgURL, password: password)
                } else {
                    self.showError("Authentication Failed")
                }
            }
        } else {
            self.showError("No Touch ID password found for this item.")
        }
    }
    
    private func mountDMG(url: URL, password: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        
        // Pass password via stdin to avoid history logging
        let pipe = Pipe()
        process.standardInput = pipe
        process.arguments = ["attach", "-stdinpass", url.path]
        
        do {
            try process.run()
            if let data = (password + "\n").data(using: .utf8) {
                pipe.fileHandleForWriting.write(data)
                pipe.fileHandleForWriting.closeFile()
            }
            process.waitUntilExit()
            
            if process.terminationStatus == 0 {
                // Success - Open Volume?
                // For now just mount
                print("Mounted!")
                // Ideally navigate to it
            }
        } catch {
            print("Mount failed: \(error)")
        }
    }
    
    // MARK: - Keychain Helpers
    
    private func savePasswordToKeychain(account: String, password: String) {
        let data = password.data(using: .utf8)!
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: account,
            kSecValueData as String: data
        ]
        
        SecItemDelete(query as CFDictionary) // Delete old
        SecItemAdd(query as CFDictionary, nil)
    }
    
    private func getPasswordFromKeychain(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        
        var dataTypeRef: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &dataTypeRef)
        
        if status == errSecSuccess, let data = dataTypeRef as? Data {
            return String(data: data, encoding: .utf8)
        }
        return nil
    }
    
    private func showError(_ message: String) {
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = "Security Error"
            alert.informativeText = message
            alert.alertStyle = .warning
            alert.runModal()
        }
    }
}
