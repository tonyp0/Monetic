import Foundation

/// A pretend bank for demos, tests, and anyone who builds Monetic without a
/// bank provider account. It needs no network or sign-in.
///
/// Every day has a fixed set of purchases decided by the date itself (its
/// weekday and day of the month), not by how many days ago it was. So the
/// same day always produces the same transactions with the same IDs, and
/// syncing again tomorrow behaves like a real bank: yesterday's pending
/// charges settle, new ones appear, and nothing is imported twice.
struct DemoBank: BankDataSource {
    /// What "today" is. Injected so tests are repeatable.
    var now: () -> Date = Date.init
    var calendar: Calendar = .current

    /// The furthest back it will ever return.
    static let historyDays = 60

    static let checking = BankAccountInfo(
        id: "demo-checking", institution: "Demo Credit Union", name: "Checking", lastFour: "4821", kind: .checking
    )
    static let savings = BankAccountInfo(
        id: "demo-savings", institution: "Demo Credit Union", name: "Savings", lastFour: "9930", kind: .savings
    )

    var displayName: String { "Demo Credit Union" }
    var isDemo: Bool { true }

    func accounts() async throws -> [BankAccountInfo] {
        [Self.checking, Self.savings]
    }

    func transactions(since: Date) async throws -> [BankTransaction] {
        feed(since: since)
    }

    // MARK: Feed

    /// The synchronous core of `transactions(since:)`, oldest first.
    func feed(since: Date) -> [BankTransaction] {
        let today = calendar.startOfDay(for: now())
        guard let earliest = calendar.date(byAdding: .day, value: -Self.historyDays, to: today) else { return [] }
        var day = max(calendar.startOfDay(for: since), earliest)
        var result: [BankTransaction] = []
        while day <= today {
            result += transactions(on: day, today: today)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return result
    }

    /// Charges from today and yesterday haven't settled yet.
    private func isPending(_ day: Date, today: Date) -> Bool {
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else { return false }
        return day >= yesterday
    }

    private func transactions(on day: Date, today: Date) -> [BankTransaction] {
        let weekday = calendar.component(.weekday, from: day)      // 1 = Sunday
        let dayOfMonth = calendar.component(.day, from: day)
        let key = Self.dayKey(day, calendar: calendar)
        let pending = isPending(day, today: today)
        let dayNumber = calendar.dateComponents([.day], from: Self.epoch(calendar), to: day).day ?? 0

        var result: [BankTransaction] = []

        let purchases = (Self.weekly[weekday] ?? []) + (Self.monthly[dayOfMonth] ?? [])
        for (index, purchase) in purchases.enumerated() {
            let amount = purchase.fixed
                ? purchase.amount
                : Self.jittered(purchase.amount, dayNumber: dayNumber, index: index)
            let postedID = "demo-\(key)-\(purchase.slug)"
            let pendingID = "demo-pending-\(key)-\(purchase.slug)"
            result.append(BankTransaction(
                id: pending ? pendingID : postedID,
                accountID: Self.checking.id,
                date: day,
                amount: amount,
                merchant: purchase.merchant,
                category: purchase.category,
                kind: .purchase,
                isPending: pending,
                replacesPendingID: pending ? nil : pendingID
            ))
        }

        // Paychecks on the 1st and 15th.
        if dayOfMonth == 1 || dayOfMonth == 15 {
            result.append(BankTransaction(
                id: "demo-\(key)-paycheck", accountID: Self.checking.id, date: day, amount: 425,
                merchant: "Campus Job Payroll", category: "income", kind: .income, isPending: false
            ))
        }

        // $40 moved to savings every Friday: the habit a trip plan asks for.
        if weekday == 6 {
            result.append(BankTransaction(
                id: "demo-\(key)-to-savings", accountID: Self.checking.id, date: day, amount: 40,
                merchant: "Transfer to Savings ••\(Self.savings.lastFour)", category: "transfer",
                kind: .transfer, isPending: false, toAccountID: Self.savings.id
            ))
        }

        return result
    }

    // MARK: Schedule

    private struct Purchase {
        let merchant: String
        let slug: String
        let category: String
        let amount: Double
        /// Bills and subscriptions charge the same every time.
        var fixed = false
    }

    /// A college student's week, by weekday (1 = Sunday).
    private static let weekly: [Int: [Purchase]] = [
        1: [Purchase(merchant: "Trader Joe's", slug: "traderjoes", category: "groceries", amount: 38.40)],
        2: [Purchase(merchant: "Starbucks", slug: "starbucks", category: "dining", amount: 6.45)],
        3: [Purchase(merchant: "Chipotle", slug: "chipotle", category: "dining", amount: 12.85),
            Purchase(merchant: "Uber", slug: "uber", category: "transportation", amount: 14.20)],
        4: [Purchase(merchant: "Campus Bookstore", slug: "bookstore", category: "shopping", amount: 9.50)],
        5: [Purchase(merchant: "Target", slug: "target", category: "shopping", amount: 27.60)],
        6: [Purchase(merchant: "DoorDash", slug: "doordash", category: "dining", amount: 24.30)],
        7: [Purchase(merchant: "AMC Theatres", slug: "amc", category: "entertainment", amount: 16.00),
            Purchase(merchant: "Shell", slug: "shell", category: "fuel", amount: 31.75)],
    ]

    /// Bills and subscriptions, by day of the month.
    private static let monthly: [Int: [Purchase]] = [
        3: [Purchase(merchant: "Spotify", slug: "spotify", category: "subscription", amount: 11.99, fixed: true)],
        5: [Purchase(merchant: "Verizon", slug: "verizon", category: "phone", amount: 45.00, fixed: true)],
        18: [Purchase(merchant: "Netflix", slug: "netflix", category: "subscription", amount: 15.49, fixed: true)],
    ]

    /// Varies an amount by up to ±15%, the same way every time for a given
    /// day, so the feed looks real but never changes between syncs.
    private static func jittered(_ amount: Double, dayNumber: Int, index: Int) -> Double {
        let step = ((dayNumber * 37 + index * 11) % 31 + 31) % 31     // 0...30
        let factor = 0.85 + Double(step) / 100
        return (amount * factor * 100).rounded() / 100
    }

    // MARK: Keys

    private static func epoch(_ calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: 2000, month: 1, day: 1)) ?? Date(timeIntervalSince1970: 0)
    }

    /// "20261206".
    static func dayKey(_ day: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
