import XCTest
import SwiftData
import MyFinanceCore
@testable import MyFinance

/// Database tests: run in Xcode (they need SwiftData, which is Apple-only).
@MainActor
final class LedgerStoreTests: XCTestCase {
    func makeStore() throws -> (LedgerStore, ModelContainer) {
        let schema = Schema(versionedSchema: SchemaV1.self)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, migrationPlan: MyFinanceMigrationPlan.self, configurations: [config])
        let store = LedgerStore(context: container.mainContext)
        try store.load()
        return (store, container)
    }

    func testSeedingIsIdempotent() throws {
        let (store, container) = try makeStore()
        try store.load()
        let count = try container.mainContext.fetchCount(FetchDescriptor<AccountRecord>())
        XCTAssertEqual(count, DefaultChart.accounts().count)
    }

    func testCreateReadUpdateDeleteRoundTrip() throws {
        let (store, container) = try makeStore()
        let bank = LedgerAccount(name: "HBL", kind: .currentBank)
        try store.addAccount(bank, colorHex: "#2563EB", iconName: "building.columns", openingBalance: Money(rupees: 50_000), openingDate: Date())
        XCTAssertEqual(store.ledger.balance(of: bank.id), Money(rupees: 50_000))

        let fuel = DefaultChart.accounts().first { $0.name == "Fuel" }!.id
        let tx = try store.ledger.factory.expense(TransactionDetails(date: Date(), description: "Shell", tags: ["car", "weekly"]),
                                                  from: bank.id, lines: [CategoryLine(categoryID: fuel, amount: Money(rupees: 4_000))])
        try store.post(tx)

        // Reload from the database to prove it persisted exactly.
        let reloaded = LedgerStore(context: container.mainContext)
        try reloaded.load()
        XCTAssertEqual(reloaded.ledger.balance(of: bank.id), Money(rupees: 46_000))
        XCTAssertEqual(reloaded.ledger.transactions[tx.id]?.tags, ["car", "weekly"])
        XCTAssertEqual(reloaded.ledger.transactions[tx.id]?.postings, tx.postings)

        var edited = tx
        edited.postings = [.debit(fuel, Money(rupees: 4_500)), .credit(bank.id, Money(rupees: 4_500))]
        try reloaded.replace(edited)
        try reloaded.setState(.archived, transactionID: tx.id)
        XCTAssertEqual(reloaded.ledger.balance(of: bank.id), Money(rupees: 45_500))
        try reloaded.setState(.deleted, transactionID: tx.id)
        XCTAssertEqual(reloaded.ledger.balance(of: bank.id), Money(rupees: 50_000))
        try reloaded.setState(.active, transactionID: tx.id)
        XCTAssertEqual(reloaded.ledger.balance(of: bank.id), Money(rupees: 45_500))
    }

    func testInvalidTransactionWritesNothing() throws {
        let (store, container) = try makeStore()
        let before = try container.mainContext.fetchCount(FetchDescriptor<TransactionRecord>())
        let bad = LedgerTransaction(kind: .expense, date: Date(), postings: [.debit(DefaultChart.bankFeesID, Money(rupees: 1))])
        XCTAssertThrowsError(try store.post(bad))
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<TransactionRecord>()), before)
    }
}
