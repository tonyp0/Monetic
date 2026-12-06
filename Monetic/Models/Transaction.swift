import Foundation
import SwiftData

@Model
final class Transaction: Identifiable {
    @Attribute(.unique) var id: UUID
    var amount: Double
    var date: Date
    var notes: String
    var category: BudgetCategory?
    var isRecurring: Bool
    var recurringFrequency: String   // "monthly" | "yearly" | "" if not recurring
    var createdAt: Date

    // MARK: Bank import
    // All defaulted, so adding them is a lightweight migration and every
    // expense entered by hand keeps working unchanged.

    /// `Source` raw value: typed in, or imported from a connected bank.
    var source: String = Source.manual.rawValue
    /// The bank's own ID for this purchase, so a sync never imports it twice.
    /// nil for manual expenses.
    var externalID: String? = nil
    /// The merchant as the bank reports it ("Chipotle").
    var merchantName: String? = nil
    /// Authorized but not settled yet. The amount can still change, or the
    /// charge can disappear.
    var isPending: Bool = false

    enum Source: String {
        case manual, bank
    }

    var isFromBank: Bool { source == Source.bank.rawValue }

    init(
        id: UUID = UUID(),
        amount: Double,
        date: Date = Date(),
        notes: String = "",
        category: BudgetCategory? = nil,
        isRecurring: Bool = false,
        recurringFrequency: String = "",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.amount = amount
        self.date = Calendar.current.startOfDay(for: date)
        self.notes = notes
        self.category = category
        self.isRecurring = isRecurring
        self.recurringFrequency = isRecurring ? recurringFrequency : ""
        self.createdAt = createdAt
    }
}
