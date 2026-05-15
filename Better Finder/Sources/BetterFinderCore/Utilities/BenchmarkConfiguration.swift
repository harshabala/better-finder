import Foundation

struct BenchmarkConfiguration {
    enum Scenario: String {
        case launch
        case directoryLoad = "dir-load"
        case search
        case globalSearch = "global-search"
    }

    let scenario: Scenario
    let initialDirectory: URL?
    let searchQuery: String?
    let timeoutSeconds: Double

    static let current: BenchmarkConfiguration? = {
        let env = ProcessInfo.processInfo.environment
        guard let rawScenario = env["BF_BENCHMARK_SCENARIO"],
              let scenario = Scenario(rawValue: rawScenario) else {
            return nil
        }

        let initialDirectory: URL?
        if let path = env["BF_INITIAL_DIRECTORY"], !path.isEmpty {
            initialDirectory = URL(fileURLWithPath: path).standardizedFileURL
        } else {
            initialDirectory = nil
        }

        let timeoutSeconds = Double(env["BF_BENCHMARK_TIMEOUT_SECONDS"] ?? "") ?? 12
        return BenchmarkConfiguration(
            scenario: scenario,
            initialDirectory: initialDirectory,
            searchQuery: env["BF_BENCHMARK_SEARCH_QUERY"],
            timeoutSeconds: max(timeoutSeconds, 3)
        )
    }()
}

extension Notification.Name {
    static let benchmarkLaunchInteractive = Notification.Name("BenchmarkLaunchInteractive")
    static let benchmarkDirectoryLoadFirstPaint = Notification.Name("BenchmarkDirectoryLoadFirstPaint")
    static let benchmarkDirectoryLoadComplete = Notification.Name("BenchmarkDirectoryLoadComplete")
    static let benchmarkSearchResultsVisible = Notification.Name("BenchmarkSearchResultsVisible")
    static let benchmarkGlobalSearchStart = Notification.Name("BenchmarkGlobalSearchStart")
    static let benchmarkGlobalSearchResultsVisible = Notification.Name("BenchmarkGlobalSearchResultsVisible")
    static let navigateToURL = Notification.Name("BetterFinder.navigateToURL")
    static let openURLsInBetterFinder = Notification.Name("BetterFinder.openURLsInBetterFinder")
    static let performGlobalSearch = Notification.Name("BetterFinder.performGlobalSearch")
    static let cutSelection = Notification.Name("BetterFinder.cutSelection")
    static let pasteCutFiles = Notification.Name("BetterFinder.pasteCutFiles")
    static let groupByChanged = Notification.Name("BetterFinder.groupByChanged")
    static let toggleTreeView = Notification.Name("BetterFinder.toggleTreeView")
    static let toggleNetworkBrowser = Notification.Name("BetterFinder.toggleNetworkBrowser")
}
