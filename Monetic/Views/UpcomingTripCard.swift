import SwiftUI

/// The compact "next trip" card on the Budget dashboard. It only reads trip
/// savings; it never feeds into the budget hero's numbers.
struct UpcomingTripCard: View {
    let trip: Trip
    let plan: SavingsPlan
    /// The last 7 days of spending in terms of the trip, when there's a
    /// budget to measure it against.
    var pulse: TripPulse? = nil
    /// Other upcoming trips after this one.
    let moreCount: Int
    let onOpen: () -> Void
    let onAdd: () -> Void

    private var code: String { trip.totalCurrencyCode }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            summary
            if let pulse {
                Rectangle().fill(Brand.hairline).frame(height: 1)
                pulseRow(pulse)
            }
        }
        .padding(.vertical, 13)
        .padding(.horizontal, 14)
        .background(
            RoundedRectangle(cornerRadius: Brand.Radius.row, style: .continuous)
                .fill(Brand.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Brand.Radius.row, style: .continuous)
                .strokeBorder(Brand.hairline, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dashboardTripCard")
    }

    private func pulseRow(_ pulse: TripPulse) -> some View {
        let tint = pulse.isSlipping ? Brand.warning : Brand.positive
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: pulse.isSlipping ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(pulse.headline(tripName: trip.name))
                    .font(Brand.display(13, .semibold))
                    .foregroundStyle(pulse.isSlipping ? tint : Brand.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(pulse.detail(currencyCode: code))
                    .font(.caption)
                    .foregroundStyle(Brand.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("dashboardTripPulse")
    }

    private var summary: some View {
        HStack(spacing: 14) {
            ProgressRing(percentage: plan.progress, lineWidth: 6, tone: .goal) {
                Image(systemName: "airplane")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Brand.accentText)
            }
            .frame(width: 50, height: 50)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text("Next trip · \(plan.countdownText)")
                    .brandLabel()
                    .accessibilityIdentifier("dashboardTripCountdown")
                Text(trip.name)
                    .font(Brand.display(16, .semibold))
                    .foregroundStyle(Brand.textPrimary)
                    .lineLimit(1)
                    .accessibilityIdentifier("dashboardTripName")
                Text(periodText)
                    .font(.caption)
                    .foregroundStyle(plan.isUnrealistic ? Brand.warning : Brand.textSecondary)
                    .lineLimit(2)
                    .accessibilityIdentifier("dashboardTripSavings")
                if moreCount > 0 {
                    Text(moreCount == 1 ? "+1 more upcoming trip" : "+\(moreCount) more upcoming trips")
                        .font(.caption2)
                        .foregroundStyle(Brand.textTertiary)
                }
            }

            Spacer(minLength: 6)

            Button(action: onAdd) {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Brand.accentText)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Brand.accent.opacity(0.14)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add to savings for \(trip.name)")
            .accessibilityIdentifier("dashboardAddSavingsButton")
        }
    }

    private var periodText: String {
        let saved = plan.saved.formatted(.currency(code: code))
        let goal = plan.goal.formatted(.currency(code: code))
        switch plan.status {
        case .funded:
            return "Fully saved: \(goal)"
        default:
            if plan.periodsLeft == 0 {
                return "\(plan.remaining.formatted(.currency(code: code))) still to save · \(saved) of \(goal)"
            }
            return "Save \(plan.perPeriodAmount.formatted(.currency(code: code))) \(plan.cadence.thisPeriodPhrase) · \(saved) of \(goal)"
        }
    }

    /// The trip the dashboard shows: the soonest that hasn't started yet,
    /// plus how many more come after it. nil when there are none.
    static func pick(from trips: [Trip], asOf date: Date, calendar: Calendar = .current) -> (trip: Trip, more: Int)? {
        let upcoming = TripList.sections(trips, asOf: date, calendar: calendar).upcoming
            .filter { $0.status(asOf: date, calendar: calendar) == .upcoming }
        guard let first = upcoming.first else { return nil }
        return (first, upcoming.count - 1)
    }
}
