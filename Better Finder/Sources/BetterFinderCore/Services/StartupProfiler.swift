import Foundation
import AppKit

class StartupProfiler {
    
    static let shared = StartupProfiler()
    
    enum StartupPhase: String, CaseIterable {
        case appInit = "AppInit"
        case windowCreation = "WindowCreation"
        case directoryLoading = "DirectoryLoading"
        case indexWarmup = "IndexWarmup"
        case ready = "Ready"
    }
    
    struct Metrics {
        let phaseDurations: [StartupPhase: TimeInterval]
        let totalDuration: TimeInterval
        let memoryAtReady: UInt64
    }
    
    private var phaseStartTimes: [StartupPhase: Date] = [:]
    private var phaseDurations: [StartupPhase: TimeInterval] = [:]
    private let startTime = Date()
    
    private init() {}
    
    func markPhaseStart(_ phase: StartupPhase) {
        phaseStartTimes[phase] = Date()
    }
    
    func markPhaseEnd(_ phase: StartupPhase) {
        guard let startTime = phaseStartTimes[phase] else { return }
        phaseDurations[phase] = Date().timeIntervalSince(startTime)
    }
    
    func getMetrics() -> Metrics {
        let memory = ProcessInfo.processInfo.physicalMemory
        return Metrics(
            phaseDurations: phaseDurations,
            totalDuration: Date().timeIntervalSince(startTime),
            memoryAtReady: memory
        )
    }
    
    func logMetrics() {
        let metrics = getMetrics()
        AppLogger.shared.info("Startup metrics: \(metrics.phaseDurations)", category: .app)
        
        for (phase, duration) in metrics.phaseDurations {
            PerformanceTelemetry.shared.recordEvent(
                "startup.\(phase.rawValue)",
                durationMs: duration * 1000
            )
        }
    }
    
    func report() -> String {
        let metrics = getMetrics()
        var lines: [String] = ["=== Startup Profile ==="]
        lines.append("Total duration: \(String(format: "%.2f", metrics.totalDuration * 1000))ms")
        lines.append("Memory at ready: \(metrics.memoryAtReady / 1024 / 1024)MB")
        lines.append("")
        lines.append("Phase breakdown:")
        for phase in StartupPhase.allCases {
            if let duration = metrics.phaseDurations[phase] {
                lines.append("  \(phase.rawValue): \(String(format: "%.2f", duration * 1000))ms")
            }
        }
        return lines.joined(separator: "\n")
    }
}
