import SwiftUI
import MyFinanceCore

/// Phase 1: chronological list of real transactions. Search, filters,
/// editing and the entry form arrive in Phase 3.
struct TransactionsView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.tr) private var tr

    var body: some View {
        let items = store.ledger.transactions.values
            .filter { $0.state == .active && $0.kind != .openingBalance }
            .sorted { $0.date > $1.date }

        Group {
            if items.isEmpty {
                EmptyStateView(systemImage: "list.bullet.rectangle", titleKey: "No transactions yet",
                               messageKey: "Use the + button to record income, expenses and transfers.")
            } else {
                List(items) { tx in TransactionRow(transaction: tx) }
            }
        }
        .navigationTitle(tr("Transactions"))
    }
}

struct TransactionRow: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.tr) private var tr
    let transaction: LedgerTransaction

    var body: some View {
        HStack(spacing: DS.Spacing.m) {
            Image(systemName: transaction.kind.systemImage)
                .foregroundStyle(transaction.kind.tint)
                .frame(width: 32, height: 32)
                .background(transaction.kind.tint.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                // User-entered text is shown as typed, never translated.
                Text(transaction.description.isEmpty ? tr(transaction.kind.titleKey) : transaction.description)
                    .font(.body)
                Text(transaction.date, format: .dateTime.day().month().year().hour().minute())
                    .font(.caption)
                    .foregroundStyle(DS.Palette.textSecondary)
            }
            Spacer()
            AmountText(money: transaction.displayAmount, tone: transaction.kind.amountTone)
        }
    }
}

extension TransactionKind {
    var titleKey: String {
        switch self {
        case .income: return "Income"
        case .expense: return "Expense"
        case .internalTransfer: return "Internal Transfer"
        case .creditCardPurchase: return "Credit Card Purchase"
        case .creditCardPayment: return "Credit Card Payment"
        case .loanGiven: return "Loan Given"
        case .loanReceived: return "Loan Received"
        case .loanRepayment: return "Loan Repayment"
        case .savingsContribution: return "Savings Contribution"
        case .installmentPayment: return "Installment Payment"
        case .refund: return "Refund"
        case .openingBalance: return "Opening Balance"
        }
    }

    var systemImage: String {
        switch self {
        case .income, .refund: return "arrow.down.left"
        case .expense, .creditCardPurchase: return "arrow.up.right"
        case .internalTransfer, .savingsContribution: return "arrow.left.arrow.right"
        case .creditCardPayment, .installmentPayment: return "creditcard"
        case .loanGiven, .loanReceived, .loanRepayment: return "person.2"
        case .openingBalance: return "flag"
        }
    }

    var tint: Color {
        switch self {
        case .income, .refund: return DS.Palette.income
        case .expense, .creditCardPurchase: return DS.Palette.expense
        case .creditCardPayment, .installmentPayment, .loanReceived: return DS.Palette.liability
        default: return DS.Palette.transfer
        }
    }

    var amountTone: AmountTone {
        switch self {
        case .income, .refund: return .income
        case .expense, .creditCardPurchase: return .expense
        default: return .neutral
        }
    }
}
