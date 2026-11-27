import SwiftUI
import MyFinanceCore

/// Phase 1: real accounts with live balances. Add/edit, statements,
/// reconciliation screens and balance history arrive in Phase 3.
struct AccountsView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.tr) private var tr

    private let sections: [(key: String, kinds: Set<AccountKind>)] = [
        ("Bank Accounts", [.currentBank, .savingsBank]),
        ("Cash & Wallets", [.cash, .digitalWallet, .otherAsset]),
        ("Credit Cards", [.creditCard]),
    ]

    var body: some View {
        let ledger = store.ledger
        let hasAny = sections.contains { !ledger.accounts(ofKinds: $0.kinds).isEmpty }
        Group {
            if !hasAny {
                EmptyStateView(systemImage: "building.columns", titleKey: "No accounts yet",
                               messageKey: "Accounts you add will appear here with their balances.")
            } else {
                List {
                    ForEach(sections, id: \.key) { section in
                        let accounts = ledger.accounts(ofKinds: section.kinds)
                        if !accounts.isEmpty {
                            Section(tr(section.key)) {
                                ForEach(accounts) { account in
                                    HStack {
                                        Text(account.name) // user-entered, not translated
                                        Spacer()
                                        AmountText(money: ledger.balance(of: account.id),
                                                   tone: account.kind == .creditCard ? .liability : .signed)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(tr("Accounts"))
    }
}
