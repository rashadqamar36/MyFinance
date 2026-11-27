import SwiftUI
import MyFinanceCore

/// Phase 1 dashboard: headline figures computed live from the ledger.
/// Charts, widget customisation and reordering arrive in Phase 6.
struct DashboardView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.tr) private var tr

    var body: some View {
        @Bindable var settings = settings
        let interval = settings.dashboardPeriod.interval(now: Date(), calendar: .current, financialYear: settings.financialYear)
        let summary = store.summary
        let totals = summary.incomeAndExpenses(in: interval)

        ScrollView {
            VStack(spacing: DS.Spacing.l) {
                Picker(tr("Period"), selection: $settings.dashboardPeriod) {
                    ForEach(PeriodPreset.dashboardChoices, id: \.self) { preset in
                        Text(tr(preset.titleKey)).tag(preset)
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity, alignment: .trailing)

                VStack(alignment: .leading, spacing: DS.Spacing.s) {
                    L("Total available balance").font(.subheadline).foregroundStyle(DS.Palette.textSecondary)
                    AmountText(money: summary.availableBalance(), font: DS.Typography.amountHero(settings.language))
                }
                .card()

                HStack(spacing: DS.Spacing.m) {
                    metric("Total income", totals.income, tone: .income)
                    metric("Total expenses", totals.expenses, tone: .expense)
                }

                metric("Credit card outstanding", summary.creditCardOutstanding(), tone: .liability)

                if store.ledger.accounts(ofKinds: [.currentBank, .savingsBank, .cash, .digitalWallet, .creditCard]).isEmpty {
                    EmptyStateView(systemImage: "building.columns", titleKey: "No accounts yet",
                                   messageKey: "Add your bank, cash and card accounts to see your real balances here.")
                        .card()
                }
            }
            .padding(DS.Spacing.l)
        }
        .background(DS.Palette.background)
        .navigationTitle(tr("Dashboard"))
    }

    private func metric(_ key: String, _ value: Money, tone: AmountTone) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            L(key).font(.caption).foregroundStyle(DS.Palette.textSecondary)
            AmountText(money: value, tone: tone, font: .title3.weight(.semibold).monospacedDigit())
        }
        .card()
    }
}

extension PeriodPreset {
    var titleKey: String {
        switch self {
        case .today: return "Today"
        case .thisWeek: return "This Week"
        case .thisMonth: return "This Month"
        case .lastMonth: return "Last Month"
        case .thisYear: return "This Year"
        case .lastYear: return "Last Year"
        case .thisFinancialYear: return "This Financial Year"
        case .lastFinancialYear: return "Last Financial Year"
        case .custom: return "Custom Date Range"
        }
    }
}
