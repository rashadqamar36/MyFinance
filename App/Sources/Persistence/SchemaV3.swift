import Foundation
import SwiftData
import MyFinanceCore

/// Schema version 3 (Phase 4): credit card details and installment plans.
/// Adds two entities only, so V2 → V3 is a lightweight migration.
/// Decimal rates are stored as strings so they round-trip exactly.
enum SchemaV3: VersionedSchema {
    static let versionIdentifier = Schema.Version(3, 0, 0)
    static var models: [any PersistentModel.Type] {
        [SchemaV1.AccountRecord.self, SchemaV1.TransactionRecord.self, SchemaV1.PostingRecord.self,
         SchemaV2.AttachmentRecord.self, CreditCardRecord.self, InstallmentPlanRecord.self]
    }

    @Model
    final class CreditCardRecord {
        var cardAccountID: UUID = UUID()
        var bankName: String = ""
        var networkRaw: String = "visa"
        var lastFour: String = ""
        var creditLimitPaisa: Int64 = 0
        var statementDay: Int = 1
        var dueAfterDays: Int = 20
        var minimumPercent: String = "5"
        var minimumFloorPaisa: Int64 = 50_000
        var colorHex: String = "#1E293B"
        var statusRaw: String = "active"
        var updatedAt: Date = Date()

        init(cardAccountID: UUID) { self.cardAccountID = cardAccountID }
    }

    @Model
    final class InstallmentPlanRecord {
        var id: UUID = UUID()
        var cardAccountID: UUID = UUID()
        var title: String = ""
        var purchasePaisa: Int64 = 0
        var numberOfInstallments: Int = 1
        var annualRatePercent: String = "0"
        var methodRaw: String = "interestFree"
        var processingFeePaisa: Int64 = 0
        var firstDueDate: Date = Date()
        var purchaseTransactionID: UUID?
        var isClosed: Bool = false
        var updatedAt: Date = Date()

        init(id: UUID) { self.id = id }
    }
}

typealias CreditCardRecord = SchemaV3.CreditCardRecord
typealias InstallmentPlanRecord = SchemaV3.InstallmentPlanRecord

extension CreditCardRecord {
    var profile: CreditCardProfile {
        CreditCardProfile(cardAccountID: cardAccountID, bankName: bankName, network: CardNetwork(rawValue: networkRaw) ?? .other,
                          lastFour: lastFour, creditLimit: Money(paisa: creditLimitPaisa), statementDay: statementDay,
                          dueAfterDays: dueAfterDays,
                          minimumPayment: MinimumPaymentRule(percent: Decimal(string: minimumPercent) ?? 5, floor: Money(paisa: minimumFloorPaisa)),
                          colorHex: colorHex, status: CardStatus(rawValue: statusRaw) ?? .active)
    }

    func apply(_ p: CreditCardProfile) {
        bankName = p.bankName
        networkRaw = p.network.rawValue
        lastFour = p.lastFour
        creditLimitPaisa = p.creditLimit.paisa
        statementDay = p.statementDay
        dueAfterDays = p.dueAfterDays
        minimumPercent = "\(p.minimumPayment.percent)"
        minimumFloorPaisa = p.minimumPayment.floor.paisa
        colorHex = p.colorHex
        statusRaw = p.status.rawValue
        updatedAt = Date()
    }
}

extension InstallmentPlanRecord {
    var plan: InstallmentPlan {
        InstallmentPlan(id: id, cardAccountID: cardAccountID, title: title, purchaseAmount: Money(paisa: purchasePaisa),
                        numberOfInstallments: numberOfInstallments, annualRatePercent: Decimal(string: annualRatePercent) ?? 0,
                        method: InstallmentInterestMethod(rawValue: methodRaw) ?? .interestFree,
                        processingFee: Money(paisa: processingFeePaisa), firstDueDate: firstDueDate,
                        purchaseTransactionID: purchaseTransactionID, isClosed: isClosed)
    }

    func apply(_ p: InstallmentPlan) {
        cardAccountID = p.cardAccountID
        title = p.title
        purchasePaisa = p.purchaseAmount.paisa
        numberOfInstallments = p.numberOfInstallments
        annualRatePercent = "\(p.annualRatePercent)"
        methodRaw = p.method.rawValue
        processingFeePaisa = p.processingFee.paisa
        firstDueDate = p.firstDueDate
        purchaseTransactionID = p.purchaseTransactionID
        isClosed = p.isClosed
        updatedAt = Date()
    }
}
