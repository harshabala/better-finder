import Foundation

/// High-performance fuzzy matcher with scoring for file names
public struct FuzzyMatcher {
    
    /// Match result with score and matched ranges
    public struct MatchResult {
        public let score: Int
        public let matchedRanges: [Range<String.Index>]
        
        public static let noMatch = MatchResult(score: 0, matchedRanges: [])
        
        public var isMatch: Bool { score > 0 }
    }
    
    /// Match a query against a target string
    /// Returns a score > 0 if matched, 0 if no match
    /// Higher scores indicate better matches
    public static func match(query: String, target: String) -> MatchResult {
        let queryLower = query.lowercased()
        let targetLower = target.lowercased()
        
        guard !queryLower.isEmpty else { return MatchResult(score: 1000, matchedRanges: []) }
        guard !targetLower.isEmpty else { return .noMatch }
        
        // Quick check: all query chars must exist in target
        var targetIndex = targetLower.startIndex
        for char in queryLower {
            guard let foundIndex = targetLower[targetIndex...].firstIndex(of: char) else {
                return .noMatch
            }
            targetIndex = targetLower.index(after: foundIndex)
        }
        
        // Calculate score with multiple factors
        var score = 0
        var matchedRanges: [Range<String.Index>] = []
        
        // Exact match bonus
        if targetLower == queryLower {
            return MatchResult(score: 10000, matchedRanges: [target.startIndex..<target.endIndex])
        }
        
        // Prefix match bonus (e.g., "doc" -> "Documents")
        if targetLower.hasPrefix(queryLower) {
            score += 5000
            let end = target.index(target.startIndex, offsetBy: query.count)
            matchedRanges.append(target.startIndex..<end)
            return MatchResult(score: score, matchedRanges: matchedRanges)
        }
        
        // Contains as substring bonus
        if let range = targetLower.range(of: queryLower) {
            score += 3000
            matchedRanges.append(originalRange(range, target: target, targetLower: targetLower))
            return MatchResult(score: score, matchedRanges: matchedRanges)
        }
        
        // Fuzzy match: consecutive character matching with bonuses
        var queryIdx = queryLower.startIndex
        var targetIdx = targetLower.startIndex
        var consecutiveMatches = 0
        var prevMatchIdx: String.Index? = nil
        var currentRangeStart: String.Index? = nil
        
        while queryIdx < queryLower.endIndex && targetIdx < targetLower.endIndex {
            let queryChar = queryLower[queryIdx]
            let targetChar = targetLower[targetIdx]
            
            if queryChar == targetChar {
                // Base match score
                score += 100
                
                // Consecutive match bonus
                if let prev = prevMatchIdx, targetLower.index(after: prev) == targetIdx {
                    consecutiveMatches += 1
                    score += consecutiveMatches * 50
                    
                    // Extend current range
                } else {
                    consecutiveMatches = 1
                    
                    // Close previous range, start new one
                    if let start = currentRangeStart, let prev = prevMatchIdx {
                        matchedRanges.append(originalClosedRange(start: start, last: prev, target: target, targetLower: targetLower))
                    }
                    currentRangeStart = targetIdx
                }
                
                // Word boundary bonus (after _, -, /, . or at start, or CamelCase)
                if targetIdx == targetLower.startIndex {
                    score += 200
                } else {
                    let prevTarget = targetLower.index(before: targetIdx)
                    let prevChar = targetLower[prevTarget]
                    if prevChar == "_" || prevChar == "-" || prevChar == "/" || prevChar == "." || prevChar == " " {
                        score += 200
                    }
                    // CamelCase: lowercase followed by uppercase in original
                    if target[targetIdx].isUppercase && target[prevTarget].isLowercase {
                        score += 150
                    }
                }
                
                prevMatchIdx = targetIdx
                queryIdx = queryLower.index(after: queryIdx)
            }
            
            targetIdx = targetLower.index(after: targetIdx)
        }
        
        // Close final range
        if let start = currentRangeStart, let prev = prevMatchIdx {
            matchedRanges.append(originalClosedRange(start: start, last: prev, target: target, targetLower: targetLower))
        }
        
        // Did we match all query characters?
        guard queryIdx == queryLower.endIndex else {
            return .noMatch
        }
        
        // Length penalty: prefer shorter targets for same query
        let lengthPenalty = max(0, (target.count - query.count) * 2)
        score = max(1, score - lengthPenalty)
        
        return MatchResult(score: score, matchedRanges: matchedRanges)
    }
    
    /// Batch match and sort results by score descending
    public static func filter<T>(
        items: [T],
        query: String,
        keyPath: KeyPath<T, String>
    ) -> [(item: T, result: MatchResult)] {
        guard !query.isEmpty else {
            return items.map { ($0, MatchResult(score: 1000, matchedRanges: [])) }
        }
        
        return items
            .map { item -> (T, MatchResult) in
                let target = item[keyPath: keyPath]
                let result = match(query: query, target: target)
                return (item, result)
            }
            .filter { $0.1.isMatch }
            .sorted { $0.1.score > $1.1.score }
    }

    private static func originalIndex(_ lowerIndex: String.Index, target: String, targetLower: String) -> String.Index {
        target.index(target.startIndex, offsetBy: targetLower.distance(from: targetLower.startIndex, to: lowerIndex))
    }

    private static func originalRange(_ lowerRange: Range<String.Index>, target: String, targetLower: String) -> Range<String.Index> {
        originalIndex(lowerRange.lowerBound, target: target, targetLower: targetLower)
            ..< originalIndex(lowerRange.upperBound, target: target, targetLower: targetLower)
    }

    private static func originalClosedRange(start: String.Index, last: String.Index, target: String, targetLower: String) -> Range<String.Index> {
        originalIndex(start, target: target, targetLower: targetLower)
            ..< originalIndex(targetLower.index(after: last), target: target, targetLower: targetLower)
    }
}
