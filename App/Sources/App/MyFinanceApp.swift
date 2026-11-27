import SwiftUI
import SwiftData
import MyFinanceCore

@main
struct MyFinanceApp: App {
    @State private var settings: AppSettings
    @State private var lock = AppLockController()
    @Environment(\.scenePhase) private var scenePhase
    private let container: ModelContainer
    @State private var store: LedgerStore
    @State private var loadError: String?

    init() {
        #if DEBUG
        if let demo = DemoMode.current {
            // Screenshot mode: in-memory sample data, never the real database.
            container = demo.container
            _settings = State(initialValue: demo.settings)
            let store = LedgerStore(context: demo.container.mainContext)
            demo.seed(store)
            _store = State(initialValue: store)
            return
        }
        #endif
        let container = Self.makeContainer()
        self.container = container
        _settings = State(initialValue: AppSettings())
        _store = State(initialValue: LedgerStore(context: container.mainContext))
    }

    private var rootView: RootView {
        #if DEBUG
        if let demo = DemoMode.current {
            return RootView(initialTab: demo.tab, initialMore: demo.moreDestination, initialQuickAdd: demo.quickAdd)
        }
        #endif
        return RootView()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let loadError {
                    // Never silently start with an empty database if the real one failed to open.
                    EmptyStateView(systemImage: "exclamationmark.triangle", titleKey: "Database could not be opened",
                                   messageKey: loadError)
                } else if settings.hasCompletedOnboarding {
                    rootView
                        .overlay { if lock.isLocked { LockScreenView().transition(.opacity) } }
                        .simultaneousGesture(TapGesture().onEnded { lock.recordInteraction() })
                } else if settings.hasSeenWelcome {
                    SetupWizardView()
                } else {
                    WelcomeView()
                }
            }
            // App-switcher snapshot protection.
            .overlay { if scenePhase != .active && settings.privacy.blurInAppSwitcher { PrivacyCover() } }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .background: lock.didEnterBackground()
                case .active:
                    lock.willEnterForeground()
                    Task { await ReminderScheduler.reschedule(store: store, language: Localizer(language: settings.language)) }
                default: break
                }
            }
            .task {
                // Session timeout while the app stays open.
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(15))
                    lock.checkInactivity()
                }
            }
            .environment(lock)
            .environment(settings)
            .environment(store)
            .environment(\.tr, Localizer(language: settings.language))
            .environment(\.locale, settings.locale)
            .environment(\.layoutDirection, settings.layoutDirection)
            .preferredColorScheme(settings.theme.colorScheme)
            .tint(DS.Palette.brand)
            .task {
                do { try store.load() } catch { loadError = error.localizedDescription }
            }
        }
        .modelContainer(container)
    }

    /// Opens the local store with complete file protection: on iPhone and iPad the
    /// database file is encrypted by the OS and unreadable while the device is locked.
    /// iCloud sync is enabled in Phase 8 by switching `cloudKitDatabase` to `.private(...)`.
    static func makeContainer() -> ModelContainer {
        let schema = Schema(versionedSchema: SchemaV3.self)
        let directory = URL.applicationSupportDirectory.appending(path: "MyFinance", directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            #if os(iOS)
            try (directory as NSURL).setResourceValue(URLFileProtection.complete, forKey: .fileProtectionKey)
            #endif
            let config = ModelConfiguration("MyFinance", schema: schema, url: directory.appending(path: "MyFinance.store"),
                                            cloudKitDatabase: .none)
            return try ModelContainer(for: schema, migrationPlan: MyFinanceMigrationPlan.self, configurations: [config])
        } catch {
            // Opening the store is not optional for a finance app; crash loudly in
            // development rather than run without the user's data.
            fatalError("Could not open the MyFinance database: \(error)")
        }
    }
}

/// Welcome screen (Part 28), followed by the setup wizard.
struct WelcomeView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.tr) private var tr

    var body: some View {
        VStack(spacing: DS.Spacing.xl) {
            Spacer()
            Image(systemName: "chart.line.uptrend.xyaxis.circle.fill")
                .font(.system(size: 88))
                .foregroundStyle(LinearGradient(colors: [DS.Palette.brand, DS.Palette.brandDeep], startPoint: .top, endPoint: .bottom))
            Text("MyFinance").font(.largeTitle.bold())
            Text(tr("Your Money. Your Control.")).font(.title3).foregroundStyle(DS.Palette.textSecondary)
            Text(tr("Track income, expenses, accounts, cards, loans and savings in Pakistani Rupees. Your data stays on your devices."))
                .multilineTextAlignment(.center)
                .foregroundStyle(DS.Palette.textSecondary)
                .padding(.horizontal, DS.Spacing.xl)
            Spacer()
            Button(tr("Start")) { settings.hasSeenWelcome = true }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, DS.Spacing.xl)
                .accessibilityIdentifier("startButton")
        }
        .padding(.bottom, DS.Spacing.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DS.Palette.background)
    }
}
