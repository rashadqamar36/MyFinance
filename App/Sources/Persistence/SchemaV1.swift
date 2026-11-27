import Foundation
import SwiftData

/// Database schema, version 1.
///
/// Design notes
/// - Amounts are stored as `Int64` paisa. No floating-point money is ever persisted.
/// - Every record has a stable `id: UUID` generated on the device that created it.
///   Sync and restore match records by this id, so re-applying a change is idempotent.
/// - CloudKit-backed SwiftData stores cannot use unique constraints or required
///   relationships, so every attribute has a default and relationships are optional.
///   Uniqueness by `id` is enforced in `LedgerStore` instead.
/// - New schema versions are added as `SchemaV2`, `SchemaV3`… and listed in
///   `MyFinanceMigrationPlan`. Never edit a shipped schema version in place.
enum SchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        [AccountRecord.self, TransactionRecord.self, PostingRecord.self]
    }

    /// A ledger account: bank, cash, wallet, credit card, loan party, category or system account.
    @Model
    final class AccountRecord {
        var id: UUID = UUID()
        var name: String = ""
        var kindRaw: String = AccountKindRaw.cash
        var parentID: UUID?
        var isArchived: Bool = false
        var isSystem: Bool = false
        // Presentation and descriptive fields (Part 6)
        var bankName: String = ""
        var details: String = ""
        var colorHex: String = "#2563EB"
        var iconName: String = "banknote"
        var sortOrder: Int = 0
        var createdAt: Date = Date()
        var updatedAt: Date = Date()

        init(id: UUID, name: String, kindRaw: String) {
            self.id = id
            self.name = name
            self.kindRaw = kindRaw
        }
    }

    /// The descriptive half of a journal entry. Its financial effect is its postings.
    @Model
    final class TransactionRecord {
        var id: UUID = UUID()
        var kindRaw: String = "expense"
        var date: Date = Date()
        var text: String = ""
        var notes: String = ""
        /// Tags joined with the unit separator (U+001F), which users cannot type.
        var tagsJoined: String = ""
        var paymentMethod: String?
        var stateRaw: String = "active"
        var refundOf: UUID?
        var savingsGoalID: UUID?
        var installmentPlanID: UUID?
        var recurringScheduleID: UUID?
        var createdAt: Date = Date()
        var updatedAt: Date = Date()
        @Relationship(deleteRule: .cascade, inverse: \PostingRecord.transaction)
        var postings: [PostingRecord]? = []

        init(id: UUID) { self.id = id }
    }

    /// One debit (positive) or credit (negative) line.
    @Model
    final class PostingRecord {
        var id: UUID = UUID()
        var accountID: UUID = UUID()
        var amountPaisa: Int64 = 0
        var memo: String?
        /// Keeps line order stable for split transactions.
        var lineIndex: Int = 0
        var transaction: TransactionRecord?

        init(accountID: UUID, amountPaisa: Int64, memo: String?, lineIndex: Int) {
            self.accountID = accountID
            self.amountPaisa = amountPaisa
            self.memo = memo
            self.lineIndex = lineIndex
        }
    }
}

/// Raw string values are stored instead of the enum so a newer app version can
/// add kinds without older versions failing to decode the store.
enum AccountKindRaw {
    static let cash = "cash"
}

typealias AccountRecord = SchemaV1.AccountRecord
typealias TransactionRecord = SchemaV1.TransactionRecord
typealias PostingRecord = SchemaV1.PostingRecord

/// Ordered list of schema versions and how to move between them.
enum MyFinanceMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self, SchemaV2.self, SchemaV3.self] }
    /// V1 → V2 only adds the Attachment entity.
    static let v1ToV2 = MigrationStage.lightweight(fromVersion: SchemaV1.self, toVersion: SchemaV2.self)
    /// V2 → V3 only adds credit card details and installment plans.
    static let v2ToV3 = MigrationStage.lightweight(fromVersion: SchemaV2.self, toVersion: SchemaV3.self)
    static var stages: [MigrationStage] { [v1ToV2, v2ToV3] }
}
