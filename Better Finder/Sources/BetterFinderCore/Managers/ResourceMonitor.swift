import Foundation
import Darwin

public class ResourceMonitor {
    public static let shared = ResourceMonitor()
    
    public struct Stats {
        public var memoryMB: Int = 0
        public var cpuPercent: Double = 0
        public var timestamp: Date = Date()
    }
    
    private var timer: Timer?
    private var previousCPUInfo: (total: UInt64, idle: UInt64) = (0, 0)
    private let lock = NSLock()
    
    private init() {}
    
    public func start(interval: TimeInterval = 1.0, callback: @escaping (Stats) -> Void) {
        stop()
        
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let stats = self.collect()
            callback(stats)
        }
    }
    
    public func stop() {
        timer?.invalidate()
        timer = nil
    }
    
    private func collect() -> Stats {
        var stats = Stats()
        
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: 1) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        if result == KERN_SUCCESS {
            stats.memoryMB = Int(info.resident_size / 1024 / 1024)
        }
        
        var cpuInfo: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0
        var numCPUs: natural_t = 0
        
        let err = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &numCPUs, &cpuInfo, &numCPUInfo)
        
        if err == KERN_SUCCESS, let info = cpuInfo {
            var total: UInt64 = 0
            var idle: UInt64 = 0
            
            for i in 0..<Int(numCPUs) {
                let offset = Int(CPU_STATE_MAX) * i
                let user = UInt64(info[offset + Int(CPU_STATE_USER)])
                let system = UInt64(info[offset + Int(CPU_STATE_SYSTEM)])
                let nice = UInt64(info[offset + Int(CPU_STATE_NICE)])
                let idleVal = UInt64(info[offset + Int(CPU_STATE_IDLE)])
                
                total += user + system + nice + idleVal
                idle += idleVal
            }
            
            let infoSize = vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), infoSize)
            
            lock.lock()
            defer { lock.unlock() }
            
            if previousCPUInfo.total > 0 {
                let totalDelta = total - previousCPUInfo.total
                let idleDelta = idle - previousCPUInfo.idle
                
                if totalDelta > 0 {
                    stats.cpuPercent = Double(totalDelta - idleDelta) / Double(totalDelta) * 100.0
                }
            }
            
            previousCPUInfo = (total, idle)
        }
        
        stats.timestamp = Date()
        return stats
    }
}
