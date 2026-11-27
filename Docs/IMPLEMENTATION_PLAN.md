# MyFinance — Technical Implementation Plan

_Your Money. Your Control._

## 1. Development environment (inspected 27 Nov 2026)

| Item | Finding | Consequence |
|---|---|---|
| Machine | Linux x86_64 cloud container (Ubuntu 24.04) | No Xcode, no iOS/macOS SDKs, no simulators |
| Swift | Swift 6.1.3 for Linux, run through the official `swift:6.1-noble` Docker image | The platform-independent financial engine (`MyFinanceCore`) is built and unit-tested here for real |
| SwiftUI, SwiftData, CloudKit, LocalAuthentication, WidgetKit, CryptoKit | Apple-only frameworks, not available on Linux | App-layer code is written and syntax-checked here, but must be compiled and tested in Xcode on a Mac |
| Apple Developer account / signing | Not available here | Needed for device install, iCloud, App Groups, TestFlight (see §6) |
| A Mac | The owner has no Mac | The app is compiled and tested on GitHub Actions macOS runners (`.github/workflows/ci.yml`); TestFlight uploads will also run there |

**What this means in practice:** the financial engine (money, ledger, accounting rules, reports, periods) is verified by tests in every phase. The SwiftUI app is compiled for the first time when the project is opened in Xcode. Nothing will be described as “production-ready” until it compiles in Xcode and passes the full test suite there.

## 2. Supported targets

- iOS / iPadOS 17.0+ and macOS 14.0+ (native multiplatform SwiftUI target, not Catalyst)
- Swift 5.10 language mode (Swift 6 toolchain), Xcode 16 or later
- Reason for 17/14: SwiftData with versioned schemas, `@Observable`, and Swift Charts features used in later phases

## 3. Architecture

```
MyFinance/
├── Package.swift              MyFinanceCore Swift package (no UI, no dependencies)
├── Sources/MyFinanceCore/     Financial engine — builds on iOS, macOS and Linux
│   ├── Money/                 Money (Int64 paisa), PKRFormatter
│   ├── Ledger/                Accounts, journal entries, TransactionFactory (accounting rules), Ledger
│   ├── Engines/               FinancialSummary: income/expense, categories, net worth, cards, reconciliation
│   └── Periods/               Time filters, financial year
├── Tests/MyFinanceCoreTests/  Engine unit tests (run on Linux CI and in Xcode)
├── App/                       SwiftUI application (iPhone, iPad, Mac)
│   ├── Sources/App            Entry point, settings
│   ├── Sources/Persistence    SwiftData schema (versioned), migration plan, LedgerStore
│   ├── Sources/DesignSystem   Tokens and reusable components
│   ├── Sources/Navigation     Tabs / sidebar, Quick Add
│   ├── Sources/Localization   In-app English ⇄ Urdu switching
│   ├── Sources/Features/...   One folder per module
│   ├── Resources              Info.plist, entitlements, assets, Localizable.xcstrings
│   └── Tests                  Database tests (SwiftData; run in Xcode)
└── project.yml                XcodeGen spec → MyFinance.xcodeproj
```

Layering (Part 2, “separate presentation, business logic, and data access”):

1. **Views** (SwiftUI) read from `LedgerStore` and `AppSettings`, never write records.
2. **LedgerStore** (data access) loads records into a `Ledger`, applies each change to the ledger first (validation), then writes records. A rejected change writes nothing.
3. **MyFinanceCore** (business logic) holds every rule and calculation as pure, testable value types.

### Persistence choice: SwiftData

SwiftData was chosen over Core Data because it has first-class versioned schemas (`VersionedSchema` + `SchemaMigrationPlan`), works on iOS and macOS from one model, and syncs to the CloudKit private database. Its CloudKit constraints (no unique attributes, optional relationships, defaults everywhere) are respected from schema v1, so turning on sync in Phase 8 does not force a migration.

## 4. Accounting model (Part 30)

MyFinance uses a **double-entry journal**. Every transaction is a set of postings (debit +, credit −) that must sum to zero, or it is rejected.

- Banks, cash, wallets, savings and **money lent** (one receivable per person) are **asset** accounts.
- Credit cards and **money borrowed** (one payable per person) are **liability** accounts.
- Income and expense **categories** (and subcategories) are income/expense accounts.
- **Opening Balance** is an equity account.

Income and expense totals are computed **only** from postings to income/expense categories. That makes the critical rules true by construction rather than by special cases:

| Transaction | Postings | Income/expense effect |
|---|---|---|
| Opening balance | Dr bank / Cr Opening Balance | none (rule 2) |
| Transfer, savings contribution | Dr to-account / Cr from-account | none (rules 1, 12) |
| Card purchase | Dr expense category / Cr card | expense once (rule 3) |
| Card payment | Dr card / Cr bank | none (rule 4) |
| Loan given / received | Dr receivable / Cr bank, or Dr bank / Cr payable | none (rules 5, 10, 11) |
| Loan repayment | principal to receivable/payable; interest to an income or expense category | interest only (rules 6–9) |
| Installment payment | Dr card (principal) + Dr interest/fee expense / Cr bank | interest and fees only (rule 15) |
| Refund | Dr account / Cr the original expense category | reduces expense (rule 13) |
| Split | one posting per category; amounts split with an exact largest-remainder allocator | sums exactly (rule 14) |

Archived transactions stay in balances (rule 16). Deleted transactions go to a recycle bin and leave balances until restored; permanent deletion is only possible from the bin (rule 17). Accounts or categories with history cannot be removed; categories can be safely reassigned first.

**Money:** `Money` stores signed `Int64` paisa. User input is parsed through `Decimal` and rounded once; arithmetic traps on overflow; rates use `Decimal` and round to the paisa. No `Double` is used for money anywhere.

## 5. Security plan (Phases 2 and 8)

| Layer | Implementation | What it protects | Honest limits |
|---|---|---|---|
| Database file | iOS Data Protection `complete` on the store directory (Phase 1); macOS: app sandbox container + FileVault | File unreadable while the device is locked | Not application-level encryption |
| Attachments | Stored in the protected container; encrypted with AES-GCM (CryptoKit) using a Keychain key (Phase 8) | Receipts at rest | Key loss = attachments unrecoverable |
| PIN | Salted PBKDF2/HKDF hash in Keychain (`WhenUnlockedThisDeviceOnly`), escalating lockout after failed attempts (Phase 2) | PIN never stored in plain text | |
| Face ID | `LocalAuthentication` with PIN fallback, re-auth on foreground and after auto-lock timeout (Phase 2) | | Simulator only fakes it |
| Backups | User-chosen password → key via PBKDF2-SHA256 (high iteration count) → AES-GCM; SHA-256 integrity manifest; never written unencrypted (Phase 8) | Exported file | Forgotten password = backup unrecoverable |
| iCloud | CloudKit private database. Transport is TLS; Apple encrypts data at rest. **Not end-to-end encrypted** unless the user enables Advanced Data Protection, and MyFinance will say so | | Apple holds keys for standard iCloud data |
| Screenshots | Privacy overlay in the app switcher; blur on `scenePhase` change; screenshot detection notice | | iOS cannot fully block screenshots or screen recording |

Whether to add application-level field encryption on top of Data Protection for synced records will be decided in Phase 8, with the key lifecycle and cross-device implications documented, because it changes how iCloud sync and recovery work.

## 6. Things that need Apple configuration (cannot be done from here)

| Feature | Needs |
|---|---|
| Install on your own iPhone | Free Apple ID works (7-day signing); paid account recommended |
| iCloud / CloudKit sync | **Paid** Apple Developer Program, iCloud container `iCloud.com.myfinance.app`, CloudKit entitlement |
| Widgets sharing data with the app | App Group entitlement (paid account) |
| TestFlight / App Store | Paid account, App Store Connect record, signing certificates |
| Face ID on device | Physical device with Face ID |

Bundle IDs use `com.myfinance.*` as placeholders; change `bundleIdPrefix` in `project.yml` to your own reverse-domain before signing.

## 7. Dependencies

None outside Apple’s SDKs. Build tooling only: XcodeGen (generates the Xcode project from `project.yml`).

## 8. Phases

| Phase | Scope | Status |
|---|---|---|
| 1 Foundation | Project structure, design system, database architecture, models, navigation, currency formatter, localization; plus the full ledger engine with tests for every Part 30 rule (built first, as the spec recommends) | **Done** — engine tested; app layer awaiting first Xcode build |
| 2 Security & onboarding | PIN, Face ID, app lock, privacy mode, 12-step setup wizard | **Done** — engine tested; app layer awaiting first Mac build |
| 3 Accounts & transactions | Account CRUD, opening balances, Smart Quick Entry with calculator, confirmation screen, history, search and filters, attachments | **Done** — engine tested; app layer awaiting first Mac build |
| 4 Credit cards | Card details, limits, statements, installment plans (flat and reducing balance), early settlement, reminders | **Done** — engine tested; app layer awaiting first Mac build |
| 5 Financial management | Categories, budgets with rollover and thresholds, loans and lending, savings goals, recurring reminders | |
| 6 Dashboard & analytics | Charts, customizable widgets, calendar, net worth | |
| 7 Reports | All report types; PDF, Excel (.xlsx), CSV export | |
| 8 Cloud & data protection | CloudKit sync with conflict review, encrypted backup and restore, recycle bin, data cleanup | |
| 9 Apple ecosystem | iPad/Mac layouts, WidgetKit, notifications | |
| 10 Release | Full test suite, security review, TestFlight preparation | |
