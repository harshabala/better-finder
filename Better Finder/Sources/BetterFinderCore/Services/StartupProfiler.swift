import Foundation
import AppKit

class StartupProfiler {
    
    static let shared = StartupProfiler()
    
    enum StartupPhase: String {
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
}
