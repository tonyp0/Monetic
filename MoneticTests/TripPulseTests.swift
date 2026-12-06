import Foundation
import Testing
@testable import Monetic

/// Weekly trip feedback. The base plan saves $1,200 over 12 weeks ($100 a
/// week) with a $1,300 monthly budget, which is $300 a week, so $200 a week
/// is free to spend.
@Suite("Trip pulse")
struct TripPulseTests {
    private let calendar = TripTests.calendar
    private var jan4: Date { TripTests.date(2027, 1, 4) }
    private var mar29: Date { TripTests.date(2027, 3, 29) }

    private func plan(saved: Double = 0, monthlyBudget: Double = 1300) -> SavingsPlan {
        SavingsPlan.make(goal: 1200, saved: saved, startDate: jan4, departureDate: mar29, cadence: .weekly,
                         asOf: jan4, calendar: calendar, monthlyBudget: monthlyBudget)
    }

    private func pulse(spent: Double, fixed: Double = 0, saved: Double = 0, monthlyBudget: Double = 1300) -> TripPulse? {
        TripPulse.make(plan: plan(saved: saved, monthlyBudget: monthlyBudget), monthlyBudget: monthlyBudget,
                       fixedMonthlyBills: fixed, spentLast7Days: spent)
    }

    @Test("Spending under the weekly pace is on pace, by how much")
    func onPace() throws {
        let result = try #require(pulse(spent: 150))
        #expect(result.weeklyAllowance == 200)
        #expect(result.state == .onPace(under: 50))
        #expect(result.headline(tripName: "Cancún") == "Your spending is on pace for Cancún")
        #expect(result.detail(currencyCode: "USD") == "$50.00 under your weekly pace")
    }

    @Test("Spending over the pace costs days of saving, rounded up")
    func slipping() throws {
        // $30 over at $100 a week ($14.29 a day) is 2.1 days, so 3.
        let result = try #require(pulse(spent: 230))
        #expect(result.state == .slipping(overBy: 30, days: 3))
        #expect(result.headline(tripName: "Cancún") == "Your last 7 days of spending could push Cancún back 3 days")
        #expect(result.detail(currencyCode: "USD") == "$30.00 over your weekly pace")
    }

    @Test("Spending exactly the pace is on pace with nothing left")
    func exactlyOnPace() {
        #expect(pulse(spent: 200)?.state == .onPace(under: 0))
    }

    @Test("Fixed monthly bills come out of the weekly pace first")
    func billsReduceAllowance() {
        // ($1,300 − $130) × 12 / 52 = $270 a week, less $100 saving.
        #expect(pulse(spent: 0, fixed: 130)?.weeklyAllowance == 170)
    }

    @Test("A very large overspend reads as 60+ days")
    func capsLongDelays() throws {
        let result = try #require(pulse(spent: 2000))
        #expect(result.headline(tripName: "Cancún") == "Your last 7 days of spending could push Cancún back 60+ days")
    }

    @Test("Nothing to say without a budget, once funded, or when bills and saving use up the week")
    func nothingToSay() {
        #expect(pulse(spent: 100, monthlyBudget: 0) == nil)
        #expect(pulse(spent: 100, saved: 1200) == nil)
        #expect(pulse(spent: 100, fixed: 900) == nil)
    }

    @Test("Only one-off expenses from the last 7 days count; recurring ones are this month's bills")
    func splitsSpending() {
        let calendar = Calendar.current
        let day = TestSupport.date(2026, 12, 10)
        let transactions = [
            Transaction(amount: 20, date: TestSupport.date(2026, 12, 4)),     // 6 days ago: counts
            Transaction(amount: 5.5, date: day),                               // today: counts
            Transaction(amount: 99, date: TestSupport.date(2026, 12, 3)),     // 7 days ago: doesn't
            Transaction(amount: 45, date: TestSupport.date(2026, 10, 5), isRecurring: true, recurringFrequency: "monthly"),
            Transaction(amount: 120, date: TestSupport.date(2025, 12, 1), isRecurring: true, recurringFrequency: "yearly"),
            Transaction(amount: 70, date: TestSupport.date(2025, 6, 1), isRecurring: true, recurringFrequency: "yearly"),
            Transaction(amount: 30, date: TestSupport.date(2027, 1, 2), isRecurring: true, recurringFrequency: "monthly"),
        ]
        let result = TripPulse.spending(transactions, asOf: day, calendar: calendar)
        #expect(result.last7Days == 25.5)
        #expect(result.fixedThisMonth == 165)
    }
}
