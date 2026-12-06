import Foundation
import Observation
import SwiftData

/// Whether a bank is connected, which accounts it has, and when it last
/// synced. Kept in UserDefaults, not SwiftData: it's a handful of settings,
/// and a real provider's access token will live in the Keychain, never here.
@Observable
@MainActor
final class BankConnection {
    private enum Key {
        static let connected = "bank.connected"
        static let accounts = "bank.accounts"
        static let lastSynced = "bank.lastSynced"
        static let handledTransfers = "bank.handledTransfers"
    }

    /// Everything this stores, so test launches can start disconnected.
    nonisolated static let storageKeys = [Key.connected, Key.accounts, Key.lastSynced, Key.handledTransfers]

    /// How far back the first sync reaches.
    static let firstSyncDays = 30
    /// Later syncs re-read this many days before the last one, so charges
    /// that settled or were cancelled since then get picked up.
    static let overlapDays = 7

    private let defaults: UserDefaults
    private let source: BankDataSource

    private(set) var isConnected: Bool
    private(set) var accounts: [BankAccountInfo]
    private(set) var lastSyncedAt: Date?
    /// Transfers into savings the user already added or ignored.
    private(set) var handledTransferIDs: Set<String>
    /// Transfers into savings that could count toward a trip, newest first.
    /// Filled by `sync`.
    private(set) var savingsSuggestions: [BankTransaction] = []
    private(set) var lastResult: BankImporter.Result?
    private(set) var isSyncing = false

    var sourceName: String { source.displayName }
    var isDemo: Bool { source.isDemo }

    /// The demo bank until a real provider is set up; see `BankDataSource`.
    init(defaults: UserDefaults = .standard, source: BankDataSource = DemoBank()) {
        self.defaults = defaults
        self.source = source
        isConnected = defaults.bool(forKey: Key.connected)
        accounts = (defaults.data(forKey: Key.accounts))
            .flatMap { try? JSONDecoder().decode([BankAccountInfo].self, from: $0) } ?? []
        lastSyncedAt = defaults.object(forKey: Key.lastSynced) as? Date
        handledTransferIDs = Set(defaults.stringArray(forKey: Key.handledTransfers) ?? [])
    }

    // MARK: Connect

    func connect(in context: ModelContext, now: Date = Date()) async throws {
        let accounts = try await source.accounts()
        self.accounts = accounts
        defaults.set(try JSONEncoder().encode(accounts), forKey: Key.accounts)
        isConnected = true
        defaults.set(true, forKey: Key.connected)
        try await sync(in: context, now: now)
    }

    func disconnect(removeImported: Bool, in context: ModelContext) throws {
        try BankImporter.disconnect(removeImported: removeImported, in: context)
        for key in Self.storageKeys {
            defaults.removeObject(forKey: key)
        }
        isConnected = false
        accounts = []
        lastSyncedAt = nil
        handledTransferIDs = []
        savingsSuggestions = []
        lastResult = nil
    }

    // MARK: Sync

    func sync(in context: ModelContext, now: Date = Date(), calendar: Calendar = .current) async throws {
        guard isConnected, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        let since = syncStart(now: now, calendar: calendar)
        let feed = try await source.transactions(since: since)
        lastResult = try BankImporter.apply(feed, coveringFrom: since, in: context, calendar: calendar)
        lastSyncedAt = now
        defaults.set(now, forKey: Key.lastSynced)

        let savingsIDs = Set(accounts.filter { $0.kind == .savings }.map(\.id))
        let fresh = feed.filter {
            $0.kind == .transfer && $0.toAccountID.map(savingsIDs.contains) == true
                && !handledTransferIDs.contains($0.id)
        }
        // Keep suggestions from earlier syncs that this feed no longer covers.
        let freshIDs = Set(fresh.map(\.id))
        savingsSuggestions = (fresh + savingsSuggestions.filter { !freshIDs.contains($0.id) && !handledTransferIDs.contains($0.id) })
            .sorted { $0.date > $1.date }
    }

    func syncStart(now: Date, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        if let lastSyncedAt {
            let overlap = calendar.date(byAdding: .day, value: -Self.overlapDays, to: calendar.startOfDay(for: lastSyncedAt))
            return overlap ?? today
        }
        return calendar.date(byAdding: .day, value: -Self.firstSyncDays, to: today) ?? today
    }

    // MARK: Savings transfers

    /// Counts a transfer into savings toward `trip`. Never done without the
    /// user tapping Add: money moved to savings isn't always for a trip.
    func addToTrip(_ transfer: BankTransaction, trip: Trip, in context: ModelContext, now: Date = Date()) throws {
        let contribution = SavingsContribution(
            amount: transfer.amount,
            date: transfer.date,
            notes: "Bank transfer to savings",
            trip: trip,
            createdAt: now
        )
        context.insert(contribution)
        try context.save()
        markHandled(transfer)
    }

    func ignore(_ transfer: BankTransaction) {
        markHandled(transfer)
    }

    private func markHandled(_ transfer: BankTransaction) {
        handledTransferIDs.insert(transfer.id)
        defaults.set(Array(handledTransferIDs), forKey: Key.handledTransfers)
        savingsSuggestions.removeAll { $0.id == transfer.id }
    }
}
