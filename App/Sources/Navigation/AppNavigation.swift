import SwiftUI
import MyFinanceCore

/// The five main tabs (Part 3).
enum MainTab: String, CaseIterable, Identifiable, Hashable {
    case dashboard, transactions, accounts, reports, more
    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .dashboard: return "Dashboard"
        case .transactions: return "Transactions"
        case .accounts: return "Accounts"
        case .reports: return "Reports"
        case .more: return "More"
        }
    }

    var systemImage: String {
        switch self {
        case .dashboard: return "square.grid.2x2.fill"
        case .transactions: return "list.bullet.rectangle.portrait.fill"
        case .accounts: return "building.columns.fill"
        case .reports: return "chart.bar.xaxis"
        case .more: return "ellipsis.circle.fill"
        }
    }
}

/// Destinations inside "More" (Part 3), with the phase that delivers each one.
enum MoreDestination: String, CaseIterable, Identifiable, Hashable {
    case creditCards, budgets, loans, savingsGoals, calendar, netWorth, recurring, settings, backup, dataManagement
    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .creditCards: return "Credit Cards"
        case .budgets: return "Budgets"
        case .loans: return "Loans & Lending"
        case .savingsGoals: return "Savings Goals"
        case .calendar: return "Financial Calendar"
        case .netWorth: return "Net Worth"
        case .recurring: return "Recurring Transactions"
        case .settings: return "Settings"
        case .backup: return "Backup & Restore"
        case .dataManagement: return "Data Management"
        }
    }

    var systemImage: String {
        switch self {
        case .creditCards: return "creditcard.fill"
        case .budgets: return "chart.pie.fill"
        case .loans: return "person.2.fill"
        case .savingsGoals: return "target"
        case .calendar: return "calendar"
        case .netWorth: return "scalemass.fill"
        case .recurring: return "arrow.triangle.2.circlepath"
        case .settings: return "gearshape.fill"
        case .backup: return "externaldrive.fill.badge.icloud"
        case .dataManagement: return "trash.slash.fill"
        }
    }

    /// Development phase (Part 32) that implements this screen.
    var phase: Int {
        switch self {
        case .creditCards: return 4
        case .budgets, .loans, .savingsGoals, .recurring: return 5
        case .calendar, .netWorth: return 6
        case .backup, .dataManagement: return 8
        case .settings: return 1
        }
    }
}

/// Quick Add actions (Part 3).
enum QuickAddAction: String, CaseIterable, Identifiable {
    case income, expense, transfer, cardPayment
    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .income: return "Add Income"
        case .expense: return "Add Expense"
        case .transfer: return "Transfer Money"
        case .cardPayment: return "Credit Card Payment"
        }
    }

    var systemImage: String {
        switch self {
        case .income: return "arrow.down.circle.fill"
        case .expense: return "arrow.up.circle.fill"
        case .transfer: return "arrow.left.arrow.right.circle.fill"
        case .cardPayment: return "creditcard.circle.fill"
        }
    }
}

/// Root navigation. Bottom tabs on iPhone; a sidebar on iPad and Mac.
struct RootView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.tr) private var tr
    @State private var selectedTab: MainTab
    @State private var quickAdd: QuickAddAction?
    @State private var morePath: [MoreDestination]

    init(initialTab: MainTab = .dashboard, initialMore: MoreDestination? = nil, initialQuickAdd: QuickAddAction? = nil) {
        _selectedTab = State(initialValue: initialTab)
        _morePath = State(initialValue: initialMore.map { [$0] } ?? [])
        _quickAdd = State(initialValue: initialQuickAdd)
    }

    var body: some View {
        Group {
            if sizeClass == .compact {
                tabLayout
            } else {
                sidebarLayout
            }
        }
        .sheet(item: $quickAdd) { action in
            QuickAddSheet(action: action)
        }
    }

    private var tabLayout: some View {
        ZStack(alignment: .bottomTrailing) {
            TabView(selection: $selectedTab) {
                ForEach(MainTab.allCases) { tab in
                    stack(for: tab)
                        .tabItem { Label(tr(tab.titleKey), systemImage: tab.systemImage) }
                        .tag(tab)
                }
            }
            QuickAddButton(selection: $quickAdd)
                .padding(.trailing, DS.Spacing.l)
                .padding(.bottom, 64) // sits above the tab bar
        }
    }

    private var sidebarLayout: some View {
        NavigationSplitView {
            List(selection: Binding<MainTab?>(get: { selectedTab }, set: { if let t = $0 { selectedTab = t } })) {
                ForEach(MainTab.allCases) { tab in
                    Label(tr(tab.titleKey), systemImage: tab.systemImage).tag(tab)
                }
            }
            .navigationTitle("MyFinance")
        } detail: {
            stack(for: selectedTab)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        QuickAddMenu(selection: $quickAdd)
                    }
                }
        }
    }

    @ViewBuilder
    private func stack(for tab: MainTab) -> some View {
        if tab == .more {
            NavigationStack(path: $morePath) { screen(for: tab) }
        } else {
            NavigationStack { screen(for: tab) }
        }
    }

    @ViewBuilder
    private func screen(for tab: MainTab) -> some View {
        switch tab {
        case .dashboard: DashboardView()
        case .transactions: TransactionsView()
        case .accounts: AccountsView()
        case .reports: PhaseNoticeView(titleKey: "Reports", phase: 7)
        case .more: MoreView()
        }
    }
}

/// Floating circular + button with the four Quick Add actions.
struct QuickAddButton: View {
    @Binding var selection: QuickAddAction?
    var body: some View {
        QuickAddMenu(selection: $selection) {
            Image(systemName: "plus")
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 58, height: 58)
                .background(LinearGradient(colors: [DS.Palette.brand, DS.Palette.brandDeep], startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
                .shadow(color: DS.Palette.brand.opacity(0.35), radius: 12, x: 0, y: 6)
        }
        .accessibilityLabel("Quick Add")
        .accessibilityIdentifier("quickAddButton")
    }
}

struct QuickAddMenu<LabelView: View>: View {
    @Environment(\.tr) private var tr
    @Binding var selection: QuickAddAction?
    let label: () -> LabelView

    init(selection: Binding<QuickAddAction?>, @ViewBuilder label: @escaping () -> LabelView) {
        _selection = selection
        self.label = label
    }

    var body: some View {
        Menu {
            ForEach(QuickAddAction.allCases) { action in
                Button { selection = action } label: { Label(tr(action.titleKey), systemImage: action.systemImage) }
            }
        } label: { label() }
    }
}

extension QuickAddMenu where LabelView == Label<Text, Image> {
    init(selection: Binding<QuickAddAction?>) {
        self.init(selection: selection) { Label("Quick Add", systemImage: "plus.circle.fill") }
    }
}

/// Shown for a screen whose phase has not been built yet. It states the plan
/// honestly rather than showing a fake screen.
struct PhaseNoticeView: View {
    @Environment(\.tr) private var tr
    let titleKey: String
    let phase: Int

    var body: some View {
        EmptyStateView(systemImage: "hammer.fill", titleKey: titleKey,
                       messageKey: String(format: tr("Scheduled for development phase %d."), phase))
            .navigationTitle(tr(titleKey))
    }
}

struct QuickAddSheet: View {
    let action: QuickAddAction
    var body: some View { QuickEntryView(action: action) }
}

struct MoreView: View {
    @Environment(\.tr) private var tr
    var body: some View {
        List(MoreDestination.allCases) { destination in
            NavigationLink(value: destination) {
                Label(tr(destination.titleKey), systemImage: destination.systemImage)
            }
        }
        .navigationTitle(tr("More"))
        .navigationDestination(for: MoreDestination.self) { destination in
            switch destination {
            case .settings: SettingsView()
            case .creditCards: CreditCardsView()
            default: PhaseNoticeView(titleKey: destination.titleKey, phase: destination.phase)
            }
        }
    }
}
