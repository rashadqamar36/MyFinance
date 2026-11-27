import Foundation
import Observation
import SwiftData
import MyFinanceCore

/// The single gateway between the database and the financial engine.
///
/// Views never write records directly. Every change goes through `LedgerStore`,
/// which applies it to an in-memory `Ledger` first (so all accounting rules are
/// validated in one place), and only then writes the records. If validation
/// fails, nothing is written.
@MainActor
@Observable
final class LedgerStore {
    private let context: ModelContext
    /// Exposed for companion stores (attachments) that share the same context.
    var modelContext: ModelContext { context }
    private(set) var ledger = Ledger()
    private(set) var lastError: String?
    /// Card details keyed by the card's ledger account ID (Phase 4).
    private(set) var cardProfiles: [UUID: CreditCardProfile] = [:]
    private(set) var installmentPlans: [InstallmentPlan] = []

    var summary: FinancialSummary { FinancialSummary(ledger: ledger) }

    init(context: ModelContext) {
        self.context = context
    }

    // MARK: Loading

    /// Loads all records. Seeds the default chart of accounts if missing.
    /// Seeding uses fixed IDs, so it never creates duplicates across devices.
    func load() throws {
        try seedDefaultsIfNeeded()
        let accounts = try context.fetch(FetchDescriptor<AccountRecord>()).map(Self.account(from:))
        let transactions = try context.fetch(FetchDescriptor<TransactionRecord>()).compactMap(Self.transaction(from:))
        ledger = Ledger(accounts: Self.dedupe(accounts), transactions: Self.dedupe(transactions))
        loadCards()
    }

    private func seedDefaultsIfNeeded() throws {
        let existing = Set(try context.fetch(FetchDescriptor<AccountRecord>()).map(\.id))
        var inserted = false
        for (order, account) in DefaultChart.accounts().enumerated() where !existing.contains(account.id) {
            let record = AccountRecord(id: account.id, name: account.name, kindRaw: account.kind.rawValue)
            record.isSystem = true
            record.sortOrder = order
            context.insert(record)
            inserted = true
        }
        if inserted { try context.save() }
    }

    // MARK: Writing

    /// Adds a money account, plus its opening-balance entry when non-zero.
    func addAccount(_ account: LedgerAccount, bankName: String = "", details: String = "",
                    colorHex: String, iconName: String, openingBalance: Money, openingDate: Date) throws {
        var working = ledger
        working.addAccount(account)
        var opening: LedgerTransaction?
        if !openingBalance.isZero {
            let tx = try working.factory.openingBalance(TransactionDetails(date: openingDate, description: "Opening balance"),
                                                        account: account.id, amount: openingBalance,
                                                        equityAccountID: DefaultChart.openingBalanceEquityID)
            try working.post(tx)
            opening = tx
        }
        let record = AccountRecord(id: account.id, name: account.name, kindRaw: account.kind.rawValue)
        record.parentID = account.parentID
        record.bankName = bankName
        record.details = details
        record.colorHex = colorHex
        record.iconName = iconName
        context.insert(record)
        if let opening { insert(opening) }
        try commit(working)
    }

    func post(_ transaction: LedgerTransaction) throws {
        var working = ledger
        try working.post(transaction)
        insert(transaction)
        try commit(working)
    }

    func replace(_ transaction: LedgerTransaction) throws {
        var working = ledger
        try working.replace(transaction)
        guard let record = try fetchTransaction(transaction.id) else { throw LedgerError.transactionNotFound(transaction.id) }
        Self.apply(transaction, to: record, in: context)
        try commit(working)
    }

    func setState(_ state: TransactionState, transactionID: UUID) throws {
        var working = ledger
        try working.setState(state, transactionID: transactionID)
        guard let record = try fetchTransaction(transactionID) else { throw LedgerError.transactionNotFound(transactionID) }
        record.stateRaw = state.rawValue
        record.updatedAt = Date()
        try commit(working)
    }

    /// Permanently deletes a transaction from the recycle bin, with its attachments.
    func purge(_ transactionID: UUID) throws {
        var working = ledger
        try working.purge(transactionID)
        guard let record = try fetchTransaction(transactionID) else { throw LedgerError.transactionNotFound(transactionID) }
        context.delete(record)
        try AttachmentStore(context: context).removeAll(for: transactionID)
        try commit(working)
    }

    // MARK: Credit cards and installment plans

    private func loadCards() {
        let cards = (try? context.fetch(FetchDescriptor<CreditCardRecord>())) ?? []
        cardProfiles = Dictionary(cards.map { ($0.cardAccountID, $0.profile) }, uniquingKeysWith: { a, _ in a })
        installmentPlans = ((try? context.fetch(FetchDescriptor<InstallmentPlanRecord>())) ?? []).map(\.plan)
            .sorted { $0.firstDueDate < $1.firstDueDate }
    }

    /// Creates a card: its ledger account, any amount already owed (as an opening
    /// balance, not an expense) and its details.
    func addCard(name: String, profile: CreditCardProfile, owedNow: Money) throws {
        try profile.validate()
        try addAccount(LedgerAccount(id: profile.cardAccountID, name: name, kind: .creditCard), bankName: profile.bankName,
                       colorHex: profile.colorHex, iconName: "creditcard.fill", openingBalance: owedNow, openingDate: Date())
        try saveCardProfile(profile)
    }

    /// Adds or updates card details for an existing card account.
    func saveCardProfile(_ profile: CreditCardProfile) throws {
        try profile.validate()
        guard ledger.accounts[profile.cardAccountID]?.kind == .creditCard else { throw LedgerError.unknownAccount(profile.cardAccountID) }
        let id = profile.cardAccountID
        let record = try context.fetch(FetchDescriptor<CreditCardRecord>(predicate: #Predicate { $0.cardAccountID == id })).first
            ?? { let r = CreditCardRecord(cardAccountID: id); context.insert(r); return r }()
        record.apply(profile)
        try context.save()
        cardProfiles[id] = profile
    }

    /// Saves a plan. When `recordPurchaseIn` is set, the purchase is also posted
    /// to the card as an expense in that category (only once, when the plan is created).
    func saveInstallmentPlan(_ plan: InstallmentPlan, recordPurchaseIn categoryID: UUID? = nil, purchaseDate: Date = Date()) throws {
        try plan.validate()
        var plan = plan
        if let categoryID, plan.purchaseTransactionID == nil {
            let tx = try ledger.factory.expense(TransactionDetails(date: purchaseDate, description: plan.title),
                                                from: plan.cardAccountID, lines: [CategoryLine(categoryID: categoryID, amount: plan.purchaseAmount)])
            try post(tx)
            plan.purchaseTransactionID = tx.id
        }
        let id = plan.id
        let record = try context.fetch(FetchDescriptor<InstallmentPlanRecord>(predicate: #Predicate { $0.id == id })).first
            ?? { let r = InstallmentPlanRecord(id: id); context.insert(r); return r }()
        record.apply(plan)
        try context.save()
        loadCards()
    }

    // MARK: Account details

    struct AccountDetails: Equatable {
        var name: String
        var bankName: String
        var details: String
        var colorHex: String
        var iconName: String
        var createdAt: Date
    }

    func details(of accountID: UUID) -> AccountDetails? {
        guard let r = try? fetchAccount(accountID) else { return nil }
        return AccountDetails(name: r.name, bankName: r.bankName, details: r.details, colorHex: r.colorHex,
                              iconName: r.iconName, createdAt: r.createdAt)
    }

    func updateAccount(_ accountID: UUID, details: AccountDetails) throws {
        guard var account = ledger.accounts[accountID], let record = try fetchAccount(accountID) else {
            throw LedgerError.unknownAccount(accountID)
        }
        var working = ledger
        account.name = details.name
        try working.updateAccount(account)
        record.name = details.name
        record.bankName = details.bankName
        record.details = details.details
        record.colorHex = details.colorHex
        record.iconName = details.iconName
        record.updatedAt = Date()
        try commit(working)
    }

    /// The opening balance entered when the account was created.
    func openingBalance(of accountID: UUID) -> Money {
        guard let tx = ledger.transactions.values.first(where: { $0.kind == .openingBalance && $0.affectsBalances && $0.postings.contains { $0.accountID == accountID } }),
              let account = ledger.accounts[accountID] else { return .zero }
        let raw = tx.postings.filter { $0.accountID == accountID }.map(\.amount).sum()
        return account.accountClass.isDebitNormal ? raw : -raw
    }

    private func fetchAccount(_ id: UUID) throws -> AccountRecord? {
        try context.fetch(FetchDescriptor<AccountRecord>(predicate: #Predicate { $0.id == id })).first
    }

    func setArchived(_ archived: Bool, accountID: UUID) throws {
        var working = ledger
        try working.setArchived(archived, accountID: accountID)
        let id = accountID
        guard let record = try context.fetch(FetchDescriptor<AccountRecord>(predicate: #Predicate { $0.id == id })).first
        else { throw LedgerError.unknownAccount(accountID) }
        record.isArchived = archived
        record.updatedAt = Date()
        try commit(working)
    }

    private func commit(_ working: Ledger) throws {
        do {
            try context.save()
            ledger = working
            lastError = nil
        } catch {
            context.rollback()
            lastError = error.localizedDescription
            throw error
        }
    }

    private func insert(_ tx: LedgerTransaction) {
        let record = TransactionRecord(id: tx.id)
        Self.apply(tx, to: record, in: context)
        context.insert(record)
    }

    private func fetchTransaction(_ id: UUID) throws -> TransactionRecord? {
        try context.fetch(FetchDescriptor<TransactionRecord>(predicate: #Predicate { $0.id == id })).first
    }

    // MARK: Mapping

    static let tagSeparator = "\u{1F}"

    static func account(from r: AccountRecord) -> LedgerAccount {
        LedgerAccount(id: r.id, name: r.name, kind: AccountKind(rawValue: r.kindRaw) ?? .otherAsset,
                      parentID: r.parentID, isArchived: r.isArchived, isSystem: r.isSystem)
    }

    static func transaction(from r: TransactionRecord) -> LedgerTransaction? {
        guard let kind = TransactionKind(rawValue: r.kindRaw) else { return nil }
        let postings = (r.postings ?? [])
            .sorted { $0.lineIndex < $1.lineIndex }
            .map { Posting(accountID: $0.accountID, amount: Money(paisa: $0.amountPaisa), memo: $0.memo) }
        return LedgerTransaction(
            id: r.id, kind: kind, date: r.date, postings: postings, description: r.text, notes: r.notes,
            tags: r.tagsJoined.isEmpty ? [] : r.tagsJoined.components(separatedBy: tagSeparator),
            paymentMethod: r.paymentMethod, state: TransactionState(rawValue: r.stateRaw) ?? .active,
            links: TransactionLinks(refundOf: r.refundOf, savingsGoalID: r.savingsGoalID,
                                    installmentPlanID: r.installmentPlanID, recurringScheduleID: r.recurringScheduleID))
    }

    static func apply(_ tx: LedgerTransaction, to r: TransactionRecord, in context: ModelContext) {
        r.kindRaw = tx.kind.rawValue
        r.date = tx.date
        r.text = tx.description
        r.notes = tx.notes
        r.tagsJoined = tx.tags.joined(separator: tagSeparator)
        r.paymentMethod = tx.paymentMethod
        r.stateRaw = tx.state.rawValue
        r.refundOf = tx.links.refundOf
        r.savingsGoalID = tx.links.savingsGoalID
        r.installmentPlanID = tx.links.installmentPlanID
        r.recurringScheduleID = tx.links.recurringScheduleID
        r.updatedAt = Date()
        for old in r.postings ?? [] { context.delete(old) }
        r.postings = tx.postings.enumerated().map { i, p in
            PostingRecord(accountID: p.accountID, amountPaisa: p.amount.paisa, memo: p.memo, lineIndex: i)
        }
    }

    /// If sync ever delivers two records with the same id, keep one (the first)
    /// instead of double-counting. Conflict review UI arrives in Phase 8.
    static func dedupe<T: Identifiable>(_ items: [T]) -> [T] where T.ID == UUID {
        var seen = Set<UUID>()
        return items.filter { seen.insert($0.id).inserted }
    }
}
