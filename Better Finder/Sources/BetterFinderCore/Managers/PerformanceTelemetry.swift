import Foundation
import CoreVideo
import CoreGraphics
import Combine
import AppKit

public class PerformanceTelemetry: ObservableObject {
    public static let shared = PerformanceTelemetry()
    
    @Published public private(set) var currentFPS: Double = 60.0
    @Published public private(set) var droppedFrames: Int = 0
    
    private var displayLink: CVDisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private let telemetryQueue = DispatchQueue(label: "com.betterfinder.telemetry")
    private var isRunning = false
    
    private struct ActiveSpan {
        let name: String
        let startedAt: TimeInterval
        let context: [String: String]
    }
    
    private var activeSpans: [UUID: ActiveSpan] = [:]
    private var appLaunchSpanID: UUID?
    private let _isEnabled: Bool = true
    
    public var isEnabled: Bool {
        _isEnabled
    }
    
    private init() {}
    
    deinit {
        stop()
    }
    
    public func start() {
        guard !isRunning else { return }
        
        var link: CVDisplayLink?
        let result = CVDisplayLinkCreateWithActiveCGDisplays(&link)
        guard result == kCVReturnSuccess, let displayLink = link else {
            DebugLogger.shared.log("PerformanceTelemetry: Failed to create CVDisplayLink")
            return
        }
        
        self.displayLink = displayLink
        
        let callback: CVDisplayLinkOutputCallback = { _, timestamp, _, _, _, userInfo -> CVReturn in
            guard let userInfo = userInfo else { return kCVReturnError }
            let telemetry = Unmanaged<PerformanceTelemetry>.fromOpaque(userInfo).takeUnretainedValue()
            telemetry.tick(timestamp: timestamp.pointee)
            return kCVReturnSuccess
        }
        
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        CVDisplayLinkSetOutputCallback(displayLink, callback, userInfo)
        CVDisplayLinkStart(displayLink)
        isRunning = true
        
        DebugLogger.shared.log("PerformanceTelemetry: Started")
    }
    
    public func stop() {
        guard isRunning, let displayLink = displayLink else { return }
        
        CVDisplayLinkStop(displayLink)
        self.displayLink = nil
        isRunning = false
        lastTimestamp = 0
        
        DispatchQueue.main.async { [weak self] in
            self?.currentFPS = 60.0
            self?.droppedFrames = 0
        }
        
        DebugLogger.shared.log("PerformanceTelemetry: Stopped")
    }
    
    private func tick(timestamp: CVTimeStamp) {
        let currentTime = Double(timestamp.videoTime) / Double(timestamp.videoTimeScale)
        
        telemetryQueue.async { [weak self] in
            guard let self = self else { return }
            
            if self.lastTimestamp > 0 {
                let delta = currentTime - self.lastTimestamp
                if delta > 0 {
                    let fps = 1.0 / delta
                    let correctedFPS = min(max(fps, 0), 240)
                    
                    DispatchQueue.main.async {
                        self.currentFPS = correctedFPS
                        if correctedFPS < 55 {
                            self.droppedFrames += 1
                        }
                    }
                }
            }
            
            self.lastTimestamp = currentTime
        }
    }
    
    public func beginAppLaunch() {
        telemetryQueue.sync {
            guard appLaunchSpanID == nil else { return }
            appLaunchSpanID = startSpanLocked("app.launch", context: [:])
        }
    }
    
    public func completeAppLaunch(context: [String: String] = [:]) {
        let spanID = telemetryQueue.sync { () -> UUID? in
            defer { appLaunchSpanID = nil }
            return appLaunchSpanID
        }
        guard let spanID else { return }
        finishSpan(spanID, status: "ok", context: context, completionEventName: "app.launch.window_interactive")
    }
    
    @discardableResult
    public func startSpan(_ name: String, context: [String: String] = [:]) -> UUID {
        telemetryQueue.sync {
            startSpanLocked(name, context: context)
        }
    }
    
    public func finishSpan(
        _ id: UUID,
        status: String = "ok",
        context: [String: String] = [:],
        completionEventName: String? = nil
    ) {
        telemetryQueue.async { [weak self] in
            guard let self = self else { return }
            guard let span = self.activeSpans.removeValue(forKey: id) else { return }
            DebugLogger.shared.log("PerformanceTelemetry: span \(span.name) finished with status \(status)")
        }
    }
    
    public func cancelSpan(
        _ id: UUID,
        context: [String: String] = [:],
        completionEventName: String? = nil
    ) {
        finishSpan(id, status: "cancelled", context: context, completionEventName: completionEventName)
    }
    
    public func recordEvent(
        _ eventName: String,
        durationMs: Double? = nil,
        status: String = "ok",
        context: [String: String] = [:]
    ) {
        DebugLogger.shared.log("PerformanceTelemetry: event \(eventName)")
    }
    
    private func startSpanLocked(_ name: String, context: [String: String]) -> UUID {
        let id = UUID()
        activeSpans[id] = ActiveSpan(
            name: name,
            startedAt: ProcessInfo.processInfo.systemUptime,
            context: context
        )
        return id
    }
}
