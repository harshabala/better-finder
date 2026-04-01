import Foundation
import CoreVideo
import CoreGraphics
import Combine
import AppKit

public struct CompletedSpan {
    public let id: UUID
    public let name: String
    public let startTime: Date
    public let durationMs: Double
    public let status: String
    public let context: [String: String]
}

public class PerformanceTelemetry: ObservableObject {
    public static let shared = PerformanceTelemetry()

    @Published public private(set) var currentFPS: Double = 60.0
    @Published public private(set) var droppedFrames: Int = 0

    private var displayLink: CVDisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private let lock = NSLock()
    private var isRunning = false

    private struct ActiveSpan {
        let name: String
        let startedAt: TimeInterval
        let wallClockStart: Date
        let context: [String: String]
    }

    private var activeSpans: [UUID: ActiveSpan] = [:]
    private var completedSpans: [CompletedSpan] = []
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
        lock.lock()
        defer { lock.unlock() }
        guard !isRunning else { return }
        
        var link: CVDisplayLink?
        let result = CVDisplayLinkCreateWithActiveCGDisplays(&link)
        guard result == kCVReturnSuccess, let displayLink = link else {
            DebugLogger.shared.log("PerformanceTelemetry: Failed to create CVDisplayLink")
            return
        }
        
        self.displayLink = displayLink
        self.isRunning = true
        
        let callback: CVDisplayLinkOutputCallback = { _, timestamp, _, _, _, userInfo -> CVReturn in
            guard let userInfo = userInfo else { return kCVReturnError }
            let telemetry = Unmanaged<PerformanceTelemetry>.fromOpaque(userInfo).takeUnretainedValue()
            telemetry.tick(timestamp: timestamp.pointee)
            return kCVReturnSuccess
        }
        
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        CVDisplayLinkSetOutputCallback(displayLink, callback, userInfo)
        CVDisplayLinkStart(displayLink)
        
        DebugLogger.shared.log("PerformanceTelemetry: Started")
    }
    
    public func stop() {
        lock.lock()
        defer { lock.unlock() }
        guard isRunning, let displayLink = displayLink else { return }
        
        CVDisplayLinkStop(displayLink)
        self.displayLink = nil
        self.isRunning = false
        self.lastTimestamp = 0
        
        DispatchQueue.main.async { [weak self] in
            self?.currentFPS = 60.0
            self?.droppedFrames = 0
        }
        
        DebugLogger.shared.log("PerformanceTelemetry: Stopped")
    }
    
    private func tick(timestamp: CVTimeStamp) {
        let currentTime = Double(timestamp.videoTime) / Double(timestamp.videoTimeScale)
        
        lock.lock()
        let localLastTimestamp = lastTimestamp
        lock.unlock()
        
        if localLastTimestamp > 0 {
            let delta = currentTime - localLastTimestamp
            if delta > 0 {
                let fps = 1.0 / delta
                let correctedFPS = min(max(fps, 0), 240)
                
                DispatchQueue.main.async { [weak self] in
                    self?.currentFPS = correctedFPS
                    if correctedFPS < 55 {
                        self?.droppedFrames += 1
                    }
                }
            }
        }
        
        lock.lock()
        lastTimestamp = currentTime
        lock.unlock()
    }
    
    public func beginAppLaunch() {
        lock.lock()
        defer { lock.unlock() }
        guard appLaunchSpanID == nil else { return }
        appLaunchSpanID = startSpanLocked("app.launch", context: [:])
    }
    
    public func completeAppLaunch(context: [String: String] = [:]) {
        lock.lock()
        let spanID = appLaunchSpanID
        appLaunchSpanID = nil
        lock.unlock()
        
        guard let spanID else { return }
        finishSpan(spanID, status: "ok", context: context, completionEventName: "app.launch.window_interactive")
    }
    
    @discardableResult
    public func startSpan(_ name: String, context: [String: String] = [:]) -> UUID {
        lock.lock()
        defer { lock.unlock() }
        return startSpanLocked(name, context: context)
    }
    
    public func finishSpan(
        _ id: UUID,
        status: String = "ok",
        context: [String: String] = [:],
        completionEventName: String? = nil
    ) {
        let finishTime = ProcessInfo.processInfo.systemUptime
        lock.lock()
        let span = activeSpans.removeValue(forKey: id)
        if let span {
            let durationMs = (finishTime - span.startedAt) * 1000.0
            var mergedContext = span.context
            for (key, value) in context {
                mergedContext[key] = value
            }
            let completed = CompletedSpan(
                id: id,
                name: completionEventName ?? span.name,
                startTime: span.wallClockStart,
                durationMs: durationMs,
                status: status,
                context: mergedContext
            )
            completedSpans.append(completed)
        }
        lock.unlock()

        if let span {
            DebugLogger.shared.log("PerformanceTelemetry: span \(span.name) finished with status \(status)")
        }
    }

    public func flushCompletedSpans() -> [CompletedSpan] {
        lock.lock()
        let flushed = completedSpans
        completedSpans.removeAll()
        lock.unlock()
        return flushed
    }

    public func writeJSONL(to url: URL) throws {
        let spans = flushCompletedSpans()
        var lines: [String] = []
        for span in spans {
            let dict: [String: Any] = [
                "event_name": span.name,
                "timestamp": ISO8601DateFormatter().string(from: span.startTime),
                "duration_ms": span.durationMs,
                "status": span.status,
                "context": span.context
            ]
            if let data = try? JSONSerialization.data(withJSONObject: dict),
               let line = String(data: data, encoding: .utf8) {
                lines.append(line)
            }
        }
        let content = lines.joined(separator: "\n") + "\n"
        try content.write(to: url, atomically: true, encoding: .utf8)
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
        if let durationMs {
            let completed = CompletedSpan(
                id: UUID(),
                name: eventName,
                startTime: Date(),
                durationMs: durationMs,
                status: status,
                context: context
            )
            lock.lock()
            completedSpans.append(completed)
            lock.unlock()
        }
        DebugLogger.shared.log("PerformanceTelemetry: event \(eventName)")
    }
    
    private func startSpanLocked(_ name: String, context: [String: String]) -> UUID {
        let id = UUID()
        activeSpans[id] = ActiveSpan(
            name: name,
            startedAt: ProcessInfo.processInfo.systemUptime,
            wallClockStart: Date(),
            context: context
        )
        return id
    }
}
