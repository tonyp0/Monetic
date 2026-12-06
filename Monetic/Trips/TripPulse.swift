import Foundation

/// The last 7 days of spending, measured against what's left of the budget
/// after fixed bills and the trip's savings plan, and said in terms of the
/// trip: "your last 7 days of spending could push Cancún back 3 days".
///
/// A rolling 7 days rather than the calendar week, so the measure is always
/// a full week of spending, not one day of it on a Sunday.
///
/// The idea: every dollar spent over the weekly pace is a dollar that can't
/// go to the trip, and at the plan's savings rate that dollar costs a
/// known number of days. Pure: no clock, no storage.
struct TripPulse: Equatable {
    enum State: Equatable {
        /// Within the weekly pace, by this much.
        case onPace(under: Double)
        /// Over the weekly pace by `overBy`, which at the plan's savings
        /// rate is about `days` more days of saving.
        case slipping(overBy: Double, days: Int)
    }

    let state: State
    /// What can be spent in a week, after fixed bills and trip savings.
    let weeklyAllowance: Double
    let spentLast7Days: Double

    /// More than this many days reads as "60+ days": past that the
    /// estimate stops meaning much.
    static let maxDays = 60

    /// nil when there's nothing honest to say: no budget, a funded or
    /// started trip, no savings dates left, or a plan that already doesn't
    /// fit the budget (the card warns about that instead).
    static func make(
        plan: SavingsPlan,
        monthlyBudget: Double,
        fixedMonthlyBills: Double,
        spentLast7Days: Double
    ) -> TripPulse? {
        guard monthlyBudget > 0, plan.periodsLeft > 0, !plan.isUnrealistic,
              plan.status != .funded, plan.status != .departed else { return nil }

        let weeklySavings = cents(plan.perPeriodAmount * Double(plan.cadence.periodsPerYear) / 52)
        guard weeklySavings > 0 else { return nil }
        let weeklyBudget = cents((monthlyBudget - fixedMonthlyBills) * 12 / 52)
        let allowance = weeklyBudget - weeklySavings
        guard allowance > 0 else { return nil }

        let spent = cents(spentLast7Days)
        let over = spent - allowance
        let state: State
        if over > 0 {
            // Days of saving the overspend costs, rounded up: a part-day
            // still pushes the date.
            let days = Int((Double(over) * 7 / Double(weeklySavings)).rounded(.up))
            state = .slipping(overBy: dollars(over), days: days)
        } else {
            state = .onPace(under: dollars(-over))
        }
        return TripPulse(state: state, weeklyAllowance: dollars(allowance), spentLast7Days: dollars(spent))
    }

    // MARK: Inputs

    /// Splits expenses into what was spent in the last 7 days, today
    /// included (one-off expenses only), and this month's fixed bills
    /// (recurring expenses), matching how `BudgetCategory.monthlySpending`
    /// counts recurring ones.
    static func spending(
        _ transactions: [Transaction],
        asOf date: Date,
        calendar: Calendar = .current
    ) -> (last7Days: Double, fixedThisMonth: Double) {
        let today = calendar.startOfDay(for: date)
        guard let weekStart = calendar.date(byAdding: .day, value: -6, to: today),
              let tomorrow = calendar.date(byAdding: .day, value: 1, to: today),
              let month = calendar.dateInterval(of: .month, for: date) else { return (0, 0) }
        var weekCents = 0
        var fixedCents = 0
        for transaction in transactions {
            let amount = cents(transaction.amount)
            if transaction.isRecurring {
                switch transaction.recurringFrequency {
                case "monthly":
                    if transaction.date < month.end { fixedCents += amount }
                case "yearly":
                    if transaction.date < month.end,
                       calendar.component(.month, from: transaction.date) == calendar.component(.month, from: date) {
                        fixedCents += amount
                    }
                default:
                    break
                }
            } else if transaction.date >= weekStart && transaction.date < tomorrow {
                weekCents += amount
            }
        }
        return (dollars(weekCents), dollars(fixedCents))
    }

    // MARK: Text

    /// "Your last 7 days of spending could push Cancún back 3 days."
    func headline(tripName: String) -> String {
        switch state {
        case .onPace:
            return "Your spending is on pace for \(tripName)"
        case .slipping(_, let days):
            let span = days > Self.maxDays ? "\(Self.maxDays)+ days" : (days == 1 ? "1 day" : "\(days) days")
            return "Your last 7 days of spending could push \(tripName) back \(span)"
        }
    }

    /// "$38.20 over your weekly pace" or "$52.00 under your weekly pace".
    func detail(currencyCode: String) -> String {
        switch state {
        case .onPace(let under):
            return "\(under.formatted(.currency(code: currencyCode))) under your weekly pace"
        case .slipping(let over, _):
            return "\(over.formatted(.currency(code: currencyCode))) over your weekly pace"
        }
    }

    var isSlipping: Bool {
        if case .slipping = state { return true }
        return false
    }

    // MARK: Cents

    private static func cents(_ amount: Double) -> Int { Int((amount * 100).rounded()) }
    private static func dollars(_ cents: Int) -> Double { Double(cents) / 100 }
}
