import XCTest
import SwiftData
import UniformTypeIdentifiers
import MyFinanceCore
@testable import MyFinance

/// Database tests: run in Xcode (they need SwiftData, which is Apple-only).
@MainActor
final class LedgerStoreTests: XCTestCase {
    func makeStore() throws -> (LedgerStore, ModelContainer) {
        let schema = Schema(versionedSchema: SchemaV3.self)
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

    /// Database migration: a store created with schema V1 opens under V2 with its data intact.
    func testMigrationFromV1ToV2KeepsData() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "migration-\(UUID().uuidString).store")
        let bankID = UUID()
        do {
            let v1 = Schema(versionedSchema: SchemaV1.self)
            let container = try ModelContainer(for: v1, configurations: [ModelConfiguration(schema: v1, url: url)])
            container.mainContext.insert(AccountRecord(id: bankID, name: "HBL", kindRaw: "currentBank"))
            try container.mainContext.save()
        }
        let v2 = Schema(versionedSchema: SchemaV3.self)
        let migrated = try ModelContainer(for: v2, migrationPlan: MyFinanceMigrationPlan.self,
                                          configurations: [ModelConfiguration(schema: v2, url: url)])
        let accounts = try migrated.mainContext.fetch(FetchDescriptor<AccountRecord>())
        XCTAssertEqual(accounts.map(\.id), [bankID])
        XCTAssertEqual(try migrated.mainContext.fetchCount(FetchDescriptor<AttachmentRecord>()), 0)
    }

    func testAttachmentAddAndRemove() throws {
        // Keep the container alive: a ModelContext crashes if its container is released.
        let (store, container) = try makeStore()
        defer { withExtendedLifetime(container) {} }
        let root = FileManager.default.temporaryDirectory.appending(path: "att-\(UUID().uuidString)")
        let attachments = AttachmentStore(context: store.modelContext, root: root)
        let txID = UUID()
        let record = try attachments.add(data: Data([0xFF, 0xD8, 0xFF]), type: .jpeg, originalName: "receipt.jpg", to: txID)
        XCTAssertTrue(FileManager.default.fileExists(atPath: attachments.url(for: record).path))
        XCTAssertEqual(attachments.attachments(for: txID).count, 1)
        XCTAssertThrowsError(try attachments.add(data: Data(), type: .plainText, originalName: "x.txt", to: txID))
        try attachments.remove(record)
        XCTAssertFalse(FileManager.default.fileExists(atPath: attachments.url(for: record).path))
    }
}
