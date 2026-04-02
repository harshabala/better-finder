import Foundation

private enum KPICheckError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case let .message(message):
            return message
        }
    }
}

private struct TelemetryEvent: Decodable {
    let eventName: String
    let durationMs: Double?
    let status: String
    let context: [String: String]?
    let timestamp: String?

    enum CodingKeys: String, CodingKey {
        case eventName = "event_name"
        case durationMs = "duration_ms"
        case status
        case context
        case timestamp
    }
}

private struct BaselineEntry: Decodable {
    let eventName: String
    let p95Ms: Double

    enum CodingKeys: String, CodingKey {
        case eventName = "event_name"
        case p95Ms = "p95_ms"
    }
}

private struct BaselineData: Decodable {
    let generatedAt: String
    let metrics: [BaselineEntry]

    enum CodingKeys: String, CodingKey {
        case generatedAt = "generated_at"
        case metrics
    }
}

private struct MetricDefinition {
    let name: String
    let eventName: String
    let thresholdP95Ms: Double
}

private struct MetricSummary: Encodable {
    let name: String
    let eventName: String
    let samples: Int
    let p50Ms: Double
    let p95Ms: Double
    let thresholdP95Ms: Double
    let pass: Bool

    enum CodingKeys: String, CodingKey {
        case name
        case eventName = "event_name"
        case samples
        case p50Ms = "p50_ms"
        case p95Ms = "p95_ms"
        case thresholdP95Ms = "threshold_p95_ms"
        case pass
    }
}

private struct InformationalMetric: Encodable {
    let name: String
    let eventName: String
    let samples: Int
    let average: Double
    let p50: Double
    let p95: Double
    let threshold: Double
    let unit: String
    let pass: Bool
    let skipped: Bool

    enum CodingKeys: String, CodingKey {
        case name
        case eventName = "event_name"
        case samples
        case average
        case p50
        case p95
        case threshold
        case unit
        case pass
        case skipped
    }
}

private struct SummaryReport: Encodable {
    let generatedAt: String
    let inputPath: String
    let overallStatus: String
    let metrics: [MetricSummary]
    let informationalMetrics: [InformationalMetric]
    let failures: [String]

    enum CodingKeys: String, CodingKey {
        case generatedAt = "generated_at"
        case inputPath = "input_path"
        case overallStatus = "overall_status"
        case metrics
        case informationalMetrics = "informational_metrics"
        case failures
    }
}

private let metricDefinitions: [MetricDefinition] = [
    MetricDefinition(
        name: "Cold Launch Time",
        eventName: "app.launch.window_interactive",
        thresholdP95Ms: 1800
    ),
    MetricDefinition(
        name: "First Directory Paint",
        eventName: "directory.load.first_paint",
        thresholdP95Ms: 350
    ),
    MetricDefinition(
        name: "Directory Load Complete",
        eventName: "directory.load.complete",
        thresholdP95Ms: 1800
    ),
    MetricDefinition(
        name: "Local Search Latency",
        eventName: "search.local.results_visible",
        thresholdP95Ms: 120
    ),
    MetricDefinition(
        name: "Global Search Latency",
        eventName: "search.global.results_visible",
        thresholdP95Ms: 250
    )
]

private enum ThresholdDirection {
    case upperBound  // value must be <= threshold
    case lowerBound  // value must be >= threshold
}

private struct ResourceMetricDefinition {
    let name: String
    let eventName: String
    let contextKey: String
    let threshold: Double
    let direction: ThresholdDirection
    let unit: String
}

private let resourceMetricDefinitions: [ResourceMetricDefinition] = [
    ResourceMetricDefinition(
        name: "Scroll FPS",
        eventName: "ui.scroll.sample",
        contextKey: "fps",
        threshold: 55,
        direction: .lowerBound,
        unit: "fps"
    ),
    ResourceMetricDefinition(
        name: "Scroll FPS (frame sample)",
        eventName: "ui.frame.sample",
        contextKey: "fps",
        threshold: 55,
        direction: .lowerBound,
        unit: "fps"
    ),
    ResourceMetricDefinition(
        name: "Memory Idle",
        eventName: "resource.memory.idle",
        contextKey: "memory_mb",
        threshold: 350,
        direction: .upperBound,
        unit: "MB"
    ),
    ResourceMetricDefinition(
        name: "CPU Idle",
        eventName: "resource.cpu.idle",
        contextKey: "cpu_percent",
        threshold: 3.0,
        direction: .upperBound,
        unit: "%"
    ),
    ResourceMetricDefinition(
        name: "Indexing Throughput",
        eventName: "indexing.run.complete",
        contextKey: "files_per_min",
        threshold: 40000,
        direction: .lowerBound,
        unit: "files/min"
    )
]

private let isoFormatter: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
}()

private let baselineDriftThreshold: Double = 0.10

@main
private struct BetterFinderKPICheck {
    static func main() {
        do {
            try run()
        } catch {
            fputs("BetterFinderKPICheck error: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    private static func run() throws {
        let options = try parseOptions(Array(CommandLine.arguments.dropFirst()))
        let inputURL = try requiredPath("input", in: options)
        let outputURL = try requiredPath("output", in: options)
        let reportURL = try optionalPath("report", in: options)
        let baselineURL = try optionalPath("baseline", in: options)

        let baselineData: BaselineData? = if let baselineURL {
            try loadBaseline(from: baselineURL)
        } else {
            nil
        }

        let events = try loadEvents(from: inputURL)
        guard !events.isEmpty else {
            throw KPICheckError.message("Telemetry input is empty: \(inputURL.path)")
        }

        var metricSummaries: [MetricSummary] = []
        var failures: [String] = []

        for definition in metricDefinitions {
            let durations = events
                .filter { $0.eventName == definition.eventName && $0.status == "ok" }
                .compactMap(\.durationMs)

            guard !durations.isEmpty else {
                failures.append("Missing metric samples for \(definition.name) (\(definition.eventName))")
                continue
            }

            let p50 = percentile(0.50, values: durations)
            let p95 = percentile(0.95, values: durations)
            let passed = p95 <= definition.thresholdP95Ms
            metricSummaries.append(
                MetricSummary(
                    name: definition.name,
                    eventName: definition.eventName,
                    samples: durations.count,
                    p50Ms: p50,
                    p95Ms: p95,
                    thresholdP95Ms: definition.thresholdP95Ms,
                    pass: passed
                )
            )

            if !passed {
                failures.append(
                    "\(definition.eventName) p95=\(format(p95))ms exceeds threshold \(format(definition.thresholdP95Ms))ms"
                )
            }

            if let baseline = baselineData?.metrics.first(where: { $0.eventName == definition.eventName }) {
                let driftLimit = baseline.p95Ms * (1.0 + baselineDriftThreshold)
                if p95 > driftLimit {
                    let driftPercent = ((p95 - baseline.p95Ms) / baseline.p95Ms) * 100
                    failures.append(
                        "\(definition.eventName) p95=\(format(p95))ms exceeds baseline \(format(baseline.p95Ms))ms by \(format(driftPercent))% (drift threshold: \(Int(baselineDriftThreshold * 100))%)"
                    )
                }
            }
        }

        for definition in resourceMetricDefinitions {
            let values = events
                .filter { $0.eventName == definition.eventName && $0.status == "ok" }
                .compactMap { event -> Double? in
                    guard let valueStr = event.context?[definition.contextKey] else { return nil }
                    return Double(valueStr)
                }

            guard !values.isEmpty else {
                failures.append("Missing metric samples for \(definition.name) (\(definition.eventName))")
                continue
            }

            let p50 = percentile(0.50, values: values)
            let p95 = percentile(0.95, values: values)
            let passed: Bool
            switch definition.direction {
            case .upperBound:
                passed = p95 <= definition.threshold
            case .lowerBound:
                passed = p95 >= definition.threshold
            }

            if !passed {
                failures.append(
                    "\(definition.name) p95=\(format(p95))\(definition.unit) \(definition.direction == .upperBound ? "exceeds" : "below") threshold \(format(definition.threshold))\(definition.unit)"
                )
            }
        }

        let overallStatus = failures.isEmpty ? "pass" : "fail"
        let summary = SummaryReport(
            generatedAt: isoFormatter.string(from: Date()),
            inputPath: inputURL.path,
            overallStatus: overallStatus,
            metrics: metricSummaries.sorted { $0.name < $1.name },
            informationalMetrics: [],
            failures: failures
        )

        try writeJSON(summary, to: outputURL)
        if let reportURL {
            try writeReport(summary: summary, to: reportURL)
        }

        if failures.isEmpty {
            print("KPI check passed")
        } else {
            print("KPI check failed")
            failures.forEach { print("- \($0)") }
            exit(2)
        }
    }

    private static func loadEvents(from url: URL) throws -> [TelemetryEvent] {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        return try String(decoding: data, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map(String.init)
            .map { line in
                guard let lineData = line.data(using: .utf8) else {
                    throw KPICheckError.message("Telemetry line is not valid UTF-8")
                }
                return try decoder.decode(TelemetryEvent.self, from: lineData)
            }
    }

    private static func loadBaseline(from url: URL) throws -> BaselineData {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        return try decoder.decode(BaselineData.self, from: data)
    }

    private static func parseOptions(_ arguments: [String]) throws -> [String: String] {
        var options: [String: String] = [:]
        var index = 0

        while index < arguments.count {
            let argument = arguments[index]
            guard argument.hasPrefix("--") else {
                throw KPICheckError.message("Unexpected argument: \(argument)")
            }
            guard index + 1 < arguments.count else {
                throw KPICheckError.message("Missing value for \(argument)")
            }
            options[String(argument.dropFirst(2))] = arguments[index + 1]
            index += 2
        }

        return options
    }

    private static func requiredPath(_ key: String, in options: [String: String]) throws -> URL {
        guard let value = options[key], !value.isEmpty else {
            throw KPICheckError.message("Missing --\(key)")
        }
        return URL(fileURLWithPath: value).standardizedFileURL
    }

    private static func optionalPath(_ key: String, in options: [String: String]) throws -> URL? {
        guard let value = options[key], !value.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: value).standardizedFileURL
    }

    private static func percentile(_ percentile: Double, values: [Double]) -> Double {
        let sorted = values.sorted()
        guard let first = sorted.first else { return 0 }
        guard sorted.count > 1 else { return first }

        let clamped = min(max(percentile, 0), 1)
        let rank = Int(ceil(clamped * Double(sorted.count))) - 1
        return sorted[max(0, min(rank, sorted.count - 1))]
    }

    private static func format(_ value: Double) -> String {
        String(format: "%.2f", value)
    }

    private static func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(value)
        try data.write(to: url, options: .atomic)
    }

    private static func writeReport(summary: SummaryReport, to url: URL) throws {
        var lines: [String] = []
        lines.append("# Better Finder KPI Report")
        lines.append("")
        lines.append("Generated: \(summary.generatedAt)")
        lines.append("Overall status: \(summary.overallStatus.uppercased())")
        lines.append("")
        lines.append("## Thresholded Metrics")
        lines.append("")
        lines.append("| Metric | Samples | P50 (ms) | P95 (ms) | Target P95 (ms) | Status |")
        lines.append("|---|---:|---:|---:|---:|---|")

        for metric in summary.metrics.sorted(by: { $0.name < $1.name }) {
            lines.append(
                "| \(metric.name) | \(metric.samples) | \(format(metric.p50Ms)) | \(format(metric.p95Ms)) | \(format(metric.thresholdP95Ms)) | \(metric.pass ? "PASS" : "FAIL") |"
            )
        }

        if !summary.informationalMetrics.isEmpty {
            lines.append("")
            lines.append("## Informational Metrics")
            lines.append("")
            lines.append("| Metric | Samples | Median | P05 |")
            lines.append("|---|---:|---:|---:|")
            for metric in summary.informationalMetrics {
                lines.append(
                    "| \(metric.name) | \(metric.samples) | \(format(metric.average)) | \(format(metric.p95)) |"
                )
            }
        }

        if summary.failures.isEmpty {
            lines.append("")
            lines.append("## Result")
            lines.append("")
            lines.append("All configured KPI thresholds passed.")
        } else {
            lines.append("")
            lines.append("## Failures")
            lines.append("")
            summary.failures.forEach { lines.append("- \($0)") }
        }

        try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}
