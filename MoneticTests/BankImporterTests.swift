import Foundation
import SwiftData
import Testing
@testable import Monetic

/// Bank import against hand-written feeds and the demo bank, in an in-memory
/// store with fixed dates.
@Suite("Bank import")
@MainActor
struct BankImporterTests {
    private let calendar = Calendar.current
    private let dec10 = TestSupport.date(2026, 12, 10)

    private func day(_ offset: Int, from date: Date? = nil) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: date ?? dec10))!
    }

    private func purchase(
        _ id: String,
        _ amount: Double,
        on date: Date,
        category: String? = "dining",
        merchant: String = "Chipotle",
        pending: Bool = false,
        replaces: String? = nil
    ) -> BankTransaction {
        BankTransaction(id: id, accountID: "checking", date: date, amount: amount, merchant: merchant,
                        category: category, kind: .purchase, isPending: pending, replacesPendingID: replaces)
    }

    private func makeStore() throws -> ModelContext {
        let context = ModelContext(try TestSupport.makeContainer())
        OnboardingView.insertStarterGroups(
            named: ["Food & Dining", "Transport", "Shopping", "Bills & Fees", "Subscriptions"], into: context
        )
        try context.save()
        return context
    }

    private func transactions(_ context: ModelContext) throws -> [Transaction] {
        try context.fetch(FetchDescriptor<Transaction>())
    }

    // MARK: Importing

    @Test("Purchases become expenses; income and transfers don't")
    func importsOnlyPurchases() throws {
        let context = try makeStore()
        let feed = [
            purchase("a", 12.85, on: day(-2)),
            BankTransaction(id: "pay", accountID: "checking", date: day(-2), amount: 425, merchant: "Payroll",
                            category: "income", kind: .income, isPending: false),
            BankTransaction(id: "move", accountID: "checking", date: day(-1), amount: 40, merchant: "To savings",
                            category: "transfer", kind: .transfer, isPending: false, toAccountID: "savings"),
        ]
        let result = try BankImporter.apply(feed, coveringFrom: day(-30), in: context)

        #expect(result == BankImporter.Result(added: 1))
        let imported = try #require(try transactions(context).first)
        #expect(try transactions(context).count == 1)
        #expect(imported.amount == 12.85)
        #expect(imported.notes == "Chipotle")
        #expect(imported.isFromBank)
        #expect(imported.externalID == "a")
        #expect(imported.category?.name == "Food & Dining")
    }

    @Test("Importing the same feed twice changes nothing the second time")
    func importIsIdempotent() throws {
        let context = try makeStore()
        let feed = [purchase("a", 12.85, on: day(-2)), purchase("b", 27.60, on: day(-1), category: "shopping")]
        try BankImporter.apply(feed, coveringFrom: day(-30), in: context)
        let second = try BankImporter.apply(feed, coveringFrom: day(-30), in: context)

        #expect(second == BankImporter.Result())
        #expect(try transactions(context).count == 2)
    }

    @Test("Bank categories land in the matching group", arguments: [
        ("dining", "Food & Dining"),
        ("groceries", "Food & Dining"),
        ("fuel", "Transport"),
        ("transportation", "Transport"),
        ("shopping", "Shopping"),
        ("phone", "Bills & Fees"),
        ("subscription", "Subscriptions"),
    ])
    func categoryMatching(bankCategory: String, group: String) throws {
        let context = try makeStore()
        try BankImporter.apply([purchase("a", 10, on: day(-1), category: bankCategory)],
                               coveringFrom: day(-30), in: context)
        #expect(try transactions(context).first?.category?.name == group)
    }

    @Test("A purchase that fits no group goes in one Other group")
    func unmatchedGoesToOther() throws {
        let context = try makeStore()
        let feed = [purchase("a", 10, on: day(-2), category: "pets"), purchase("b", 20, on: day(-1), category: nil)]
        try BankImporter.apply(feed, coveringFrom: day(-30), in: context)

        let others = try context.fetch(FetchDescriptor<BudgetCategory>()).filter { $0.name == "Other" }
        #expect(others.count == 1)
        #expect(others.first?.transactions.count == 2)
    }

    // MARK: Pending charges

    @Test("A pending charge that settles updates the same expense and keeps the user's note")
    func pendingSettles() throws {
        let context = try makeStore()
        try BankImporter.apply([purchase("p1", 24.30, on: day(-1), pending: true)], coveringFrom: day(-30), in: context)
        let expense = try #require(try transactions(context).first)
        #expect(expense.isPending)
        expense.notes = "Dinner with Sam"

        // Settled two days later with a new ID and a tip added.
        let result = try BankImporter.apply([purchase("s1", 28.00, on: day(-1), replaces: "p1")],
                                            coveringFrom: day(-30), in: context)

        #expect(result == BankImporter.Result(updated: 1))
        let all = try transactions(context)
        #expect(all.count == 1)
        #expect(all.first?.externalID == "s1")
        #expect(all.first?.isPending == false)
        #expect(all.first?.amount == 28.00)
        #expect(all.first?.notes == "Dinner with Sam")
    }

    @Test("A pending charge that disappears is removed, but only inside the synced days")
    func cancelledHoldIsRemoved() throws {
        let context = try makeStore()
        let old = purchase("old", 5, on: day(-20), pending: true)
        let hold = purchase("hold", 50, on: day(-1), pending: true)
        try BankImporter.apply([old, hold], coveringFrom: day(-30), in: context)

        // The next sync only covers the last week, and the hold is gone.
        let result = try BankImporter.apply([], coveringFrom: day(-7), in: context)

        #expect(result.removed == 1)
        #expect(try transactions(context).map(\.externalID) == ["old"])
    }

    // MARK: Expenses typed in by hand

    @Test("A bank charge matching a typed-in expense links to it instead of adding another")
    func linksManualExpense() throws {
        let context = try makeStore()
        let food = try #require(try context.fetch(FetchDescriptor<BudgetCategory>()).first { $0.name == "Food & Dining" })
        let shopping = try #require(try context.fetch(FetchDescriptor<BudgetCategory>()).first { $0.name == "Shopping" })
        let typed = try TestSupport.addTransaction(12.85, to: shopping, on: day(-3), in: context)
        typed.notes = "Lunch"

        let result = try BankImporter.apply([purchase("a", 12.85, on: day(-1))], coveringFrom: day(-30), in: context)

        #expect(result == BankImporter.Result(linked: 1))
        let all = try transactions(context)
        #expect(all.count == 1)
        #expect(typed.externalID == "a")
        #expect(typed.notes == "Lunch")
        #expect(typed.category?.id == shopping.id)
        #expect(!typed.isFromBank)
        #expect(food.transactions.isEmpty)
    }

    @Test("Typed-in expenses more than 3 days away, or a different amount, aren't linked")
    func doesNotLinkDistantOrDifferent() throws {
        let context = try makeStore()
        let group = try TestSupport.makeGroup("Food & Dining", in: context)
        try TestSupport.addTransaction(12.85, to: group, on: day(-6), in: context)
        try TestSupport.addTransaction(12.80, to: group, on: day(-1), in: context)

        let result = try BankImporter.apply([purchase("a", 12.85, on: day(-1))], coveringFrom: day(-30), in: context)

        #expect(result == BankImporter.Result(added: 1))
    }

    // MARK: Disconnecting

    @Test("Disconnecting can remove imported expenses but always keeps typed-in ones")
    func disconnect() throws {
        let context = try makeStore()
        let group = try TestSupport.makeGroup("Food & Dining", in: context)
        let typed = try TestSupport.addTransaction(12.85, to: group, on: day(-2), in: context)
        try BankImporter.apply([purchase("a", 12.85, on: day(-2)), purchase("b", 9, on: day(-1))],
                               coveringFrom: day(-30), in: context)
        #expect(try transactions(context).count == 2)

        try BankImporter.disconnect(removeImported: true, in: context)

        let left = try transactions(context)
        #expect(left.count == 1)
        #expect(left.first?.id == typed.id)
        #expect(typed.externalID == nil)
    }

    // MARK: Demo bank

    private func demoBank(now: Date) -> DemoBank {
        DemoBank(now: { now }, calendar: calendar)
    }

    @Test("The demo bank gives the same feed every time, with only today and yesterday pending")
    func demoFeedIsStable() {
        let bank = demoBank(now: dec10)
        let first = bank.feed(since: day(-30))
        #expect(first == bank.feed(since: day(-30)))
        #expect(!first.isEmpty)
        #expect(Set(first.map(\.id)).count == first.count)

        let pendingDays = Set(first.filter(\.isPending).map { calendar.startOfDay(for: $0.date) })
        #expect(pendingDays.isSubset(of: [day(0), day(-1)]))
        #expect(first.contains { $0.kind == .income })
        #expect(first.contains { $0.kind == .transfer && $0.toAccountID == DemoBank.savings.id })
    }

    @Test("Syncing the demo bank days later settles its pending charges without duplicates")
    func demoBankSettlesOverTime() throws {
        let context = try makeStore()
        let firstFeed = demoBank(now: dec10).feed(since: day(-30))
        try BankImporter.apply(firstFeed, coveringFrom: day(-30), in: context)
        let pendingBefore = try transactions(context).filter(\.isPending).count
        #expect(pendingBefore > 0)

        let dec13 = day(3)
        let later = demoBank(now: dec13).feed(since: day(-7))
        let result = try BankImporter.apply(later, coveringFrom: day(-7), in: context)

        #expect(result.removed == 0)
        #expect(result.updated >= pendingBefore)
        let all = try transactions(context)
        #expect(Set(all.compactMap(\.externalID)).count == all.count)
        // Only Dec 12 and 13 can still be pending.
        #expect(all.filter(\.isPending).allSatisfy { $0.date >= day(-1, from: dec13) })
        let expectedPurchases = demoBank(now: dec13).feed(since: day(-30)).filter { $0.kind == .purchase }.count
        #expect(all.count == expectedPurchases)
    }

    // MARK: Connection

    @Test("Connecting imports the demo bank and offers savings transfers for a trip")
    func connectionOffersSavingsTransfers() async throws {
        let context = try makeStore()
        let defaults = try #require(UserDefaults(suiteName: "BankImporterTests-\(UUID().uuidString)"))
        let connection = BankConnection(defaults: defaults, source: demoBank(now: dec10))
        try await connection.connect(in: context, now: dec10)

        #expect(connection.isConnected)
        #expect(connection.accounts.count == 2)
        #expect(connection.lastResult?.added ?? 0 > 0)
        let transfer = try #require(connection.savingsSuggestions.first)

        let trip = Trip(name: "Cancún", destination: "Cancún, Mexico", startDate: day(60), endDate: day(66),
                        travelers: 2, estimatedTotal: 1200, estimateSource: Trip.EstimateSource.manual.rawValue,
                        notes: "", createdAt: dec10)
        context.insert(trip)
        try context.save()
        try connection.addToTrip(transfer, trip: trip, in: context, now: dec10)

        #expect(trip.totalSaved == transfer.amount)
        #expect(!connection.savingsSuggestions.contains { $0.id == transfer.id })

        // A later sync, even from a fresh launch, doesn't offer it again.
        let relaunched = BankConnection(defaults: defaults, source: demoBank(now: dec10))
        try await relaunched.sync(in: context, now: dec10)
        #expect(!relaunched.savingsSuggestions.contains { $0.id == transfer.id })
        #expect(relaunched.lastResult == BankImporter.Result())
    }
}
