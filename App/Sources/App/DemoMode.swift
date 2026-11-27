#if DEBUG
import Foundation
import SwiftData
import MyFinanceCore

/// Screenshot mode, compiled into Debug builds only (never into Release or the App Store).
///
/// Launched with `-demoScreen <name>` (plus optional `-demoLanguage ur` and
/// `-demoTheme dark`), the app opens an in-memory database filled with clearly
/// sample figures, so screenshots can be taken without touching real data.
/// Nothing is written to disk, the Keychain or the user's preferences.
@MainActor
struct DemoMode {
    enum Screen: String {
        case welcome, setup, dashboard, transactions, accounts, reports, more, cards, entry, settings
    }

    let screen: Screen
    let container: ModelContainer
    let settings: AppSettings

    var tab: MainTab {
        switch screen {
        case .transactions: return .transactions
        case .accounts: return .accounts
        case .reports: return .reports
        case .more, .cards, .settings: return .more
        default: return .dashboard
        }
    }

    var moreDestination: MoreDestination? {
        switch screen {
        case .cards: return .creditCards
        case .settings: return .settings
        default: return nil
        }
    }

    var quickAdd: QuickAddAction? { screen == .entry ? .expense : nil }

    static let current: DemoMode? = make()

    private static func make() -> DemoMode? {
        let args = UserDefaults.standard
        guard let raw = args.string(forKey: "demoScreen"), let screen = Screen(rawValue: raw) else { return nil }

        let suite = "MyFinance.demo"
        UserDefaults.standard.removePersistentDomain(forName: suite)
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        let settings = AppSettings(defaults: defaults)
        settings.language = args.string(forKey: "demoLanguage") == "ur" ? .urdu : .english
        switch args.string(forKey: "demoTheme") {
        case "dark": settings.theme = .dark
        case "light": settings.theme = .light
        default: settings.theme = .system
        }
        settings.hasSeenWelcome = screen != .welcome
        settings.hasCompletedOnboarding = screen != .welcome && screen != .setup

        let schema = Schema(versionedSchema: SchemaV3.self)
        let config = ModelConfiguration("MyFinanceDemo", schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        guard let container = try? ModelContainer(for: schema, migrationPlan: MyFinanceMigrationPlan.self, configurations: [config]) else {
            return nil
        }
        return DemoMode(screen: screen, container: container, settings: settings)
    }

    /// Fills the in-memory store with sample accounts and transactions dated in the current month.
    func seed(_ store: LedgerStore) {
        do {
            try store.load()
            guard settings.hasCompletedOnboarding else { return }
            try Self.seedSampleData(store)
        } catch {
            assertionFailure("Demo seeding failed: \(error)")
        }
    }

    private static func seedSampleData(_ store: LedgerStore) throws {
        let calendar = Calendar.current
        let now = Date()
        let monthStart = calendar.dateInterval(of: .month, for: now)?.start ?? now
        /// A date `daysAgo` before now, kept inside the current month so the dashboard shows it.
        func day(_ daysAgo: Int) -> Date {
            let d = calendar.date(byAdding: .day, value: -daysAgo, to: now) ?? now
            return max(d, monthStart.addingTimeInterval(Double(10 + daysAgo) * 3600))
        }
        let openingDate = calendar.date(byAdding: .month, value: -2, to: monthStart) ?? monthStart
        func category(_ name: String) throws -> UUID {
            guard let id = store.ledger.accounts.values.first(where: { $0.name == name })?.id else {
                throw LedgerError.unknownAccount(UUID())
            }
            return id
        }

        let bank = LedgerAccount(name: "Meezan Current", kind: .currentBank)
        let savings = LedgerAccount(name: "HBL Savings", kind: .savingsBank)
        let cash = LedgerAccount(name: "Cash Wallet", kind: .cash)
        let wallet = LedgerAccount(name: "JazzCash", kind: .digitalWallet)
        try store.addAccount(bank, bankName: "Meezan Bank", colorHex: "#0E7C66", iconName: "building.columns.fill",
                             openingBalance: Money(rupees: 185_000), openingDate: openingDate)
        try store.addAccount(savings, bankName: "HBL", colorHex: "#2563EB", iconName: "banknote.fill",
                             openingBalance: Money(rupees: 450_000), openingDate: openingDate)
        try store.addAccount(cash, colorHex: "#D97706", iconName: "wallet.pass.fill",
                             openingBalance: Money(rupees: 12_500), openingDate: openingDate)
        try store.addAccount(wallet, colorHex: "#DC2626", iconName: "iphone",
                             openingBalance: Money(rupees: 8_200), openingDate: openingDate)

        let cardID = UUID()
        let profile = CreditCardProfile(cardAccountID: cardID, bankName: "HBL", network: .visa, lastFour: "4821",
                                        creditLimit: Money(rupees: 300_000), statementDay: 20, dueAfterDays: 20,
                                        colorHex: "#1E293B")
        try store.addCard(name: "HBL Platinum", profile: profile, owedNow: Money(rupees: 24_300))

        let f = store.ledger.factory
        func expense(_ days: Int, _ text: String, _ from: UUID, _ cat: String, _ rupees: Int64) throws {
            try store.post(f.expense(TransactionDetails(date: day(days), description: text), from: from,
                                     lines: [CategoryLine(categoryID: category(cat), amount: Money(rupees: rupees))]))
        }
        try store.post(f.income(TransactionDetails(date: day(26), description: "Monthly salary"), into: bank.id,
                                lines: [CategoryLine(categoryID: category("Salary"), amount: Money(rupees: 245_000))]))
        try store.post(f.income(TransactionDetails(date: day(12), description: "Freelance project"), into: wallet.id,
                                lines: [CategoryLine(categoryID: category("Business Income"), amount: Money(rupees: 35_000))]))
        try expense(24, "Imtiaz Supermarket", bank.id, "Groceries", 18_450)
        try expense(20, "K-Electric bill", bank.id, "Electricity", 14_230)
        try expense(18, "PSO petrol", cash.id, "Fuel", 9_800)
        try expense(15, "Dinner with family", profile.cardAccountID, "Restaurants", 6_500)
        try expense(9, "Eid shopping", profile.cardAccountID, "Shopping", 22_000)
        try expense(6, "PTCL internet", wallet.id, "Internet", 4_999)
        try expense(3, "Pharmacy", cash.id, "Medical", 2_350)
        try expense(1, "Careem rides", wallet.id, "Transportation", 1_870)
        try store.post(f.savingsContribution(TransactionDetails(date: day(25), description: "Monthly saving"),
                                             from: bank.id, to: savings.id, amount: Money(rupees: 50_000), goalID: nil))
        try store.post(f.creditCardPayment(TransactionDetails(date: day(10), description: "Card bill payment"),
                                           from: bank.id, card: cardID, amount: Money(rupees: 24_300)))

        let plan = InstallmentPlan(cardAccountID: cardID, title: "Samsung Galaxy phone", purchaseAmount: Money(rupees: 180_000),
                                   numberOfInstallments: 6, firstDueDate: calendar.date(byAdding: .day, value: 12, to: now) ?? now)
        try store.saveInstallmentPlan(plan, recordPurchaseIn: category("Shopping"), purchaseDate: day(4))
    }
}
#endif
