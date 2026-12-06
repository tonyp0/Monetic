import SwiftUI
import SwiftData

/// Settings → Bank. Connects a bank, shows its accounts, syncs, and offers
/// transfers into savings as trip contributions. Uses the demo bank until a
/// real provider is set up (see `BankDataSource`).
struct BankConnectionView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var trips: [Trip]
    @State private var connection = BankConnection()
    @State private var errorMessage: String?
    @State private var confirmingDisconnect = false

    /// The trip a savings transfer would count toward: the next one.
    private var nextTrip: Trip? {
        UpcomingTripCard.pick(from: trips, asOf: Date())?.trip
    }

    /// Transfers into savings worth offering: with a trip planned, only
    /// those made since its savings started.
    private var suggestions: [BankTransaction] {
        guard let start = nextTrip?.savingsStart() else { return connection.savingsSuggestions }
        return connection.savingsSuggestions.filter { $0.date >= start }
    }

    var body: some View {
        ZStack {
            BrandBackground()

            ScrollView {
                VStack(spacing: Brand.Space.stack) {
                    if connection.isConnected {
                        accountsCard
                        syncCard
                        if !suggestions.isEmpty {
                            suggestionsCard
                        }
                        disconnectButton
                    } else {
                        connectCard
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(Brand.danger)
                    }
                    if connection.isDemo {
                        demoNote
                    }
                }
                .padding(.horizontal, Brand.Space.gutter)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("Bank")
                    .font(Brand.display(16, .semibold))
                    .foregroundStyle(Brand.textPrimary)
            }
        }
        .task { await run { try await connection.sync(in: modelContext) } }
        .confirmationDialog("Disconnect \(connection.sourceName)?", isPresented: $confirmingDisconnect,
                            titleVisibility: .visible) {
            Button("Disconnect and Remove Imported Expenses", role: .destructive) {
                disconnect(removeImported: true)
            }
            Button("Disconnect and Keep Expenses") {
                disconnect(removeImported: false)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Expenses you typed in yourself are always kept.")
        }
    }

    // MARK: Not connected

    private var connectCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "building.columns.fill")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(Brand.accentText)
                .accessibilityHidden(true)

            Text("Connect your bank")
                .font(Brand.display(20, .semibold))
                .foregroundStyle(Brand.textPrimary)

            VStack(alignment: .leading, spacing: 8) {
                bullet("tray.and.arrow.down", "Purchases come in on their own, sorted into your groups.")
                bullet("airplane", "Your trip card tells you how your spending affects your trip.")
                bullet("arrow.up.right.circle", "Money you move to savings can count toward a trip, if you say so.")
            }

            Button {
                Task { await run { try await connection.connect(in: modelContext) } }
            } label: {
                Text(connection.isDemo ? "Connect Demo Bank" : "Connect Bank")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(connection.isSyncing)
            .accessibilityIdentifier("connectBankButton")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .brandCard()
    }

    private func bullet(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Brand.accentText)
                .frame(width: 18)
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Brand.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Connected

    private var accountsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(connection.sourceName).brandLabel()
            ForEach(connection.accounts) { account in
                HStack {
                    Image(systemName: account.kind == .savings ? "banknote" : "creditcard")
                        .foregroundStyle(Brand.accentText)
                        .frame(width: 22)
                        .accessibilityHidden(true)
                    Text(account.shortName)
                        .font(Brand.display(15, .medium))
                        .foregroundStyle(Brand.textPrimary)
                    Spacer()
                    Text(account.kind.rawValue.capitalized)
                        .font(.caption)
                        .foregroundStyle(Brand.textTertiary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .brandCard()
        .accessibilityIdentifier("bankAccountsCard")
    }

    private var syncCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Last synced")
                        .font(Brand.display(15, .medium))
                        .foregroundStyle(Brand.textPrimary)
                    Group {
                        if connection.isSyncing {
                            Text("Syncing…")
                        } else if let last = connection.lastSyncedAt {
                            Text(last, format: .relative(presentation: .named))
                        } else {
                            Text("Not yet")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(Brand.textSecondary)
                }
                Spacer()
                Button("Sync Now") {
                    Task { await run { try await connection.sync(in: modelContext) } }
                }
                .buttonStyle(SoftButtonStyle())
                .fixedSize()
                .disabled(connection.isSyncing)
                .accessibilityIdentifier("syncBankButton")
            }

            if let result = connection.lastResult {
                Text(Self.summary(result))
                    .font(.caption)
                    .foregroundStyle(Brand.textTertiary)
                    .accessibilityIdentifier("bankSyncSummary")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .brandCard()
    }

    private var suggestionsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Moved to savings").brandLabel()
            if let trip = nextTrip {
                Text("Count these toward \(trip.name)?")
                    .font(.caption)
                    .foregroundStyle(Brand.textTertiary)
            } else {
                Text("Plan a trip to count these toward it.")
                    .font(.caption)
                    .foregroundStyle(Brand.textTertiary)
            }

            ForEach(suggestions) { transfer in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(transfer.amount, format: .currency(code: Currency.code))
                            .font(Brand.number(15, .semibold))
                            .foregroundStyle(Brand.textPrimary)
                        Text(transfer.date, style: .date)
                            .font(.caption)
                            .foregroundStyle(Brand.textTertiary)
                    }
                    Spacer()
                    Button("Ignore") { connection.ignore(transfer) }
                        .font(.subheadline)
                        .foregroundStyle(Brand.textSecondary)
                        .buttonStyle(.plain)
                    if let trip = nextTrip {
                        Button("Add") {
                            do {
                                try connection.addToTrip(transfer, trip: trip, in: modelContext)
                                SavingsReminderCoordinator.shared.syncAll(in: modelContext)
                            } catch {
                                errorMessage = "Couldn't add that transfer: \(error.localizedDescription)"
                            }
                        }
                        .buttonStyle(SoftButtonStyle())
                        .fixedSize()
                        .accessibilityIdentifier("addTransferToTripButton")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .brandCard()
    }

    private var disconnectButton: some View {
        Button("Disconnect Bank") { confirmingDisconnect = true }
            .buttonStyle(DestructiveButtonStyle())
            .accessibilityIdentifier("disconnectBankButton")
    }

    private var demoNote: some View {
        Text("This is a demo bank with sample purchases, so you can try bank sync without an account. Real banks will connect through Teller once it's set up.")
            .font(.caption)
            .foregroundStyle(Brand.textTertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }

    // MARK: Actions

    private func disconnect(removeImported: Bool) {
        do {
            try connection.disconnect(removeImported: removeImported, in: modelContext)
        } catch {
            errorMessage = "Couldn't disconnect: \(error.localizedDescription)"
        }
    }

    private func run(_ action: () async throws -> Void) async {
        errorMessage = nil
        do {
            try await action()
        } catch {
            errorMessage = "Couldn't reach your bank: \(error.localizedDescription)"
        }
    }

    /// "12 new · 3 updated · 2 matched to ones you entered".
    static func summary(_ result: BankImporter.Result) -> String {
        guard result.changedAnything else { return "Everything's up to date." }
        var parts: [String] = []
        if result.added > 0 { parts.append("\(result.added) new") }
        if result.updated > 0 { parts.append("\(result.updated) updated") }
        if result.linked > 0 { parts.append("\(result.linked) matched to ones you entered") }
        if result.removed > 0 { parts.append("\(result.removed) cancelled") }
        return parts.joined(separator: " · ")
    }
}
