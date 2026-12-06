import Foundation
import SwiftData

// MARK: - Category matching

/// Picks which of the user's spending groups a bank purchase belongs in,
/// from the bank's category and the group names. Pure: no storage.
enum BankCategoryMatcher {
    /// Words to look for in a group's name, for each bank category, most
    /// specific first. Works with the onboarding groups and with most names
    /// people make up themselves.
    static let keywords: [String: [String]] = [
        "dining":         ["dining", "restaurant", "eat", "food"],
        "groceries":      ["grocer", "food"],
        "transportation": ["transport", "commute", "car", "uber", "ride"],
        "fuel":           ["gas", "fuel", "transport", "car"],
        "shopping":       ["shopping", "shop", "store"],
        "entertainment":  ["entertainment", "fun", "movie", "going out"],
        "phone":          ["bill", "phone", "utilit", "fee"],
        "utilities":      ["bill", "utilit", "fee"],
        "subscription":   ["subscription", "streaming", "bill"],
        "health":         ["health", "fitness", "gym", "medical"],
    ]

    /// The group to file a purchase under, or nil when no name fits.
    static func group(for bankCategory: String?, in groups: [BudgetCategory]) -> BudgetCategory? {
        guard let bankCategory, let words = keywords[bankCategory.lowercased()] else { return nil }
        let ordered = groups.sorted { $0.sortOrder < $1.sortOrder }
        for word in words {
            if let match = ordered.first(where: { $0.name.lowercased().contains(word) }) {
                return match
            }
        }
        return nil
    }
}

// MARK: - Import

/// Merges a bank feed into the stored expenses. Safe to run as often as you
/// like: running it twice on the same feed changes nothing the second time.
///
/// - New purchases become expenses, filed under the best-matching group.
/// - A purchase that matches one the user already typed in (same amount,
///   within a few days) is linked to it instead of added again, keeping the
///   user's own note and group.
/// - A pending charge that settles updates the same expense, so any change
///   the user made to it is kept.
/// - A pending charge that vanished from the feed (a cancelled hold) is
///   removed.
/// - Income and transfers are never expenses.
enum BankImporter {
    struct Result: Equatable {
        var added = 0
        var updated = 0
        var linked = 0
        var removed = 0

        var changedAnything: Bool { added + updated + linked + removed > 0 }
    }

    /// Group made for purchases that fit none of the user's groups.
    static let fallbackGroupName = "Other"
    static let fallbackGroupIcon = "🏦"

    /// How far apart a typed-in expense and a bank charge can be and still
    /// count as the same purchase.
    static let manualMatchDays = 3

    @MainActor
    @discardableResult
    static func apply(
        _ feed: [BankTransaction],
        coveringFrom windowStart: Date,
        in context: ModelContext,
        calendar: Calendar = .current
    ) throws -> Result {
        var result = Result()
        let all = try context.fetch(FetchDescriptor<Transaction>())
        var byExternalID: [String: Transaction] = [:]
        for transaction in all {
            if let id = transaction.externalID { byExternalID[id] = transaction }
        }
        var unlinkedManual = all.filter { !$0.isFromBank && $0.externalID == nil }
        var groups = try context.fetch(FetchDescriptor<BudgetCategory>())

        let purchases = feed.filter { $0.kind == .purchase }
        var seenIDs = Set<String>()

        for purchase in purchases {
            seenIDs.insert(purchase.id)

            // Already imported: refresh what the bank may have changed.
            if let existing = byExternalID[purchase.id] {
                if refresh(existing, from: purchase, calendar: calendar) { result.updated += 1 }
                continue
            }

            // A pending charge has settled under a new ID.
            if let pendingID = purchase.replacesPendingID, let existing = byExternalID[pendingID] {
                byExternalID[pendingID] = nil
                existing.externalID = purchase.id
                byExternalID[purchase.id] = existing
                refresh(existing, from: purchase, calendar: calendar)
                result.updated += 1
                continue
            }

            // Typed in by hand already: link it rather than count it twice.
            if let index = manualMatchIndex(for: purchase, in: unlinkedManual, calendar: calendar) {
                let manual = unlinkedManual.remove(at: index)
                manual.externalID = purchase.id
                manual.merchantName = purchase.merchant
                manual.isPending = purchase.isPending
                byExternalID[purchase.id] = manual
                result.linked += 1
                continue
            }

            let group = BankCategoryMatcher.group(for: purchase.category, in: groups)
                ?? fallbackGroup(in: context, groups: &groups)
            let transaction = Transaction(
                amount: purchase.amount,
                date: purchase.date,
                notes: purchase.merchant,
                category: group
            )
            transaction.source = Transaction.Source.bank.rawValue
            transaction.externalID = purchase.id
            transaction.merchantName = purchase.merchant
            transaction.isPending = purchase.isPending
            context.insert(transaction)
            byExternalID[purchase.id] = transaction
            result.added += 1
        }

        // Holds that dropped off the feed were cancelled. Only judge the days
        // this feed covers; older ones simply weren't asked for.
        let start = calendar.startOfDay(for: windowStart)
        for (id, transaction) in byExternalID
        where transaction.isPending && transaction.date >= start && !seenIDs.contains(id) {
            if transaction.isFromBank {
                context.delete(transaction)
            } else {
                unlink(transaction)
            }
            result.removed += 1
        }

        try context.save()
        return result
    }

    /// Undoes a connection. With `removeImported`, expenses the bank added
    /// are deleted; either way, expenses the user typed in are kept and just
    /// unlinked from the bank.
    @MainActor
    static func disconnect(removeImported: Bool, in context: ModelContext) throws {
        let linked = try context.fetch(FetchDescriptor<Transaction>()).filter { $0.externalID != nil || $0.isFromBank }
        for transaction in linked {
            if transaction.isFromBank && removeImported {
                context.delete(transaction)
            } else if !transaction.isFromBank {
                unlink(transaction)
            }
        }
        try context.save()
    }

    // MARK: Helpers

    /// Copies what can change between syncs. Never touches the user's note
    /// or group. Returns whether anything changed.
    @discardableResult
    private static func refresh(_ transaction: Transaction, from purchase: BankTransaction, calendar: Calendar) -> Bool {
        let day = calendar.startOfDay(for: purchase.date)
        let changed = transaction.amount != purchase.amount
            || transaction.isPending != purchase.isPending
            || transaction.date != day
        transaction.amount = purchase.amount
        transaction.isPending = purchase.isPending
        transaction.date = day
        return changed
    }

    private static func manualMatchIndex(for purchase: BankTransaction, in manual: [Transaction],
                                         calendar: Calendar) -> Int? {
        let cents = Int((purchase.amount * 100).rounded())
        let day = calendar.startOfDay(for: purchase.date)
        return manual.firstIndex { transaction in
            guard !transaction.isRecurring, Int((transaction.amount * 100).rounded()) == cents else { return false }
            let gap = calendar.dateComponents([.day], from: transaction.date, to: day).day ?? .max
            return abs(gap) <= manualMatchDays
        }
    }

    private static func unlink(_ transaction: Transaction) {
        transaction.externalID = nil
        transaction.merchantName = nil
        transaction.isPending = false
    }

    @MainActor
    private static func fallbackGroup(in context: ModelContext, groups: inout [BudgetCategory]) -> BudgetCategory {
        if let existing = groups.first(where: { $0.name == fallbackGroupName }) { return existing }
        let group = AddCategoryView.makeCategory(name: fallbackGroupName, icon: fallbackGroupIcon,
                                                 existingCount: groups.count)
        context.insert(group)
        // Saved before any expense joins it: on iOS 18 an expense inserted in
        // the same save as a brand-new group can lose its link to it.
        try? context.save()
        groups.append(group)
        return group
    }
}
