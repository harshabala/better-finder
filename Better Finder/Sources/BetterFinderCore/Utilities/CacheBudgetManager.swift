import Foundation

final class CacheBudgetManager {
    static let shared = CacheBudgetManager()

    struct Budget {
        let name: String
        let maxBytes: Int
        var currentBytes: Int
    }

    private var budgets: [Budget] = []
    private let queue = DispatchQueue(label: "BetterFinder.CacheBudgetManager", qos: .utility)

    private init() {
        budgets = [
            Budget(name: "thumbnails", maxBytes: ThumbnailManager.memoryBudgetBytes, currentBytes: 0),
            Budget(name: "metadata", maxBytes: MetadataHotCache.memoryBudgetBytes, currentBytes: 0)
        ]
    }

    func registerCache(name: String, maxBytes: Int) {
        queue.sync {
            if let index = budgets.firstIndex(where: { $0.name == name }) {
                budgets[index] = Budget(name: name, maxBytes: maxBytes, currentBytes: budgets[index].currentBytes)
            } else {
                budgets.append(Budget(name: name, maxBytes: maxBytes, currentBytes: 0))
            }
        }
    }

    func updateUsage(name: String, bytes: Int) {
        queue.sync {
            if let index = budgets.firstIndex(where: { $0.name == name }) {
                budgets[index].currentBytes = bytes
            }
        }
    }

    func incrementUsage(name: String, bytes: Int) {
        queue.sync {
            if let index = budgets.firstIndex(where: { $0.name == name }) {
                budgets[index].currentBytes += bytes
            }
        }
    }

    func decrementUsage(name: String, bytes: Int) {
        queue.sync {
            if let index = budgets.firstIndex(where: { $0.name == name }) {
                budgets[index].currentBytes = max(0, budgets[index].currentBytes - bytes)
            }
        }
    }

    func isOverBudget(name: String) -> Bool {
        queue.sync {
            guard let budget = budgets.first(where: { $0.name == name }) else { return false }
            return budget.currentBytes >= budget.maxBytes
        }
    }

    func budget(for name: String) -> Budget? {
        queue.sync {
            budgets.first(where: { $0.name == name })
        }
    }

    func enforceBudgets() {
        queue.sync {
            for (index, budget) in budgets.enumerated() {
                if budget.currentBytes > budget.maxBytes {
                    let overage = budget.currentBytes - budget.maxBytes
                    evictFromCache(name: budget.name, overage: overage)
                    // The eviction callback is responsible for calling decrementUsage,
                    // which updates currentBytes. Only clamp here as a safety net.
                    budgets[index].currentBytes = max(0, budgets[index].currentBytes)
                }
            }
        }
    }

    private func evictFromCache(name: String, overage: Int) {
        switch name {
        case "thumbnails":
            ThumbnailManager.shared.evictLRU(bytesToFree: overage)
        case "metadata":
            MetadataHotCache.shared.evictLRU(bytesToFree: overage)
        default:
            break
        }
    }

    func allBudgets() -> [Budget] {
        queue.sync { budgets }
    }

    func memoryPressureNotification() {
        enforceBudgets()
    }
}
