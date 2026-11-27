import Foundation

/// Decides which items a retention pass removes. Pure, so it can be tested exhaustively.
enum RetentionPlanner {
    struct Candidate: Sendable, Equatable {
        let id: UUID
        let lastCopiedAt: Date
        let totalBytes: Int
        /// Pinned or in a collection.
        let isPermanent: Bool
    }

    /// Returns the identifiers to delete, applying, in order: maximum age, maximum count,
    /// then maximum storage. Oldest items (by last copy) are removed first.
    /// Permanent items (pinned or in a collection) are never removed and do not count against limits.
    static func itemsToDelete(from candidates: [Candidate], policy: RetentionPolicy, now: Date) -> [UUID] {
        let eligible =
            candidates
            .filter { !$0.isPermanent }
            .sorted { $0.lastCopiedAt > $1.lastCopiedAt }  // newest first

        var deleted: [UUID] = []
        var kept: [Candidate] = []

        for candidate in eligible {
            if let maxAge = policy.maxAge, now.timeIntervalSince(candidate.lastCopiedAt) > maxAge {
                deleted.append(candidate.id)
            } else {
                kept.append(candidate)
            }
        }

        let maxItems = max(policy.maxItems, 0)
        if kept.count > maxItems {
            deleted.append(contentsOf: kept[maxItems...].map(\.id))
            kept.removeSubrange(maxItems...)
        }

        var totalBytes = kept.reduce(0) { $0 + $1.totalBytes }
        while totalBytes > policy.maxBytes, let oldest = kept.popLast() {
            totalBytes -= oldest.totalBytes
            deleted.append(oldest.id)
        }
        return deleted
    }
}
