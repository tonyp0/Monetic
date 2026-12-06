import Foundation

// MARK: - Bank data

/// One account at a connected bank, as the bank describes it.
struct BankAccountInfo: Codable, Equatable, Identifiable {
    enum Kind: String, Codable {
        case checking, savings, credit
    }

    let id: String
    let institution: String
    let name: String
    let lastFour: String
    let kind: Kind

    /// "Checking ••4821".
    var shortName: String { "\(name) ••\(lastFour)" }
}

/// One line from a bank's transaction feed, normalized so the rest of the
/// app never sees a provider's own format.
struct BankTransaction: Equatable, Identifiable {
    enum Kind: Equatable {
        /// Money spent. Imported as an expense.
        case purchase
        /// Money coming in (a paycheck). Not imported.
        case income
        /// Money moved between the user's own accounts. Never an expense;
        /// a move into savings can be offered as a trip contribution.
        case transfer
    }

    /// The bank's ID. Stable for the life of the transaction.
    let id: String
    let accountID: String
    /// The day it happened.
    let date: Date
    /// Always positive. `kind` says which way the money went.
    let amount: Double
    let merchant: String
    /// The bank's own category ("dining", "groceries"), if it gives one.
    let category: String?
    let kind: Kind
    let isPending: Bool
    /// A settled charge whose pending version had a different ID: the ID of
    /// that pending charge, so the import updates it instead of adding a
    /// second copy.
    var replacesPendingID: String? = nil
    /// For a transfer: the user's account the money went to.
    var toAccountID: String? = nil
}

// MARK: - Source

/// Where bank data comes from. Today that is `DemoBank`, a pretend bank that
/// needs no account or network. A real provider (Teller, through a small
/// server that holds its certificate) plugs in here without changing the
/// import, the screens or the tests.
protocol BankDataSource {
    /// Shown on the connection screen.
    var displayName: String { get }
    /// True for pretend data, so the screens can say so.
    var isDemo: Bool { get }

    func accounts() async throws -> [BankAccountInfo]
    /// Every transaction on or after `since`, across all accounts.
    func transactions(since: Date) async throws -> [BankTransaction]
}
