# Phase 1 Report — Foundation

## Objective

Lay the foundation: project structure, database architecture and models, design system, navigation, PKR currency formatter and localization. Following the spec’s recommendation, the **financial engine was built first**, and every mandatory accounting rule (Part 30) now has an automated test.

## Completed functionality

**Financial engine (`MyFinanceCore`) — built and tested**
- `Money`: exact PKR amounts in `Int64` paisa; parsing of user input (`1,500.50`, `Rs. 2,00,000`), half-away-from-zero rounding, overflow trapping, exact even and proportional allocation for split transactions.
- `PKRFormatter`: `Rs. 10,000`, Pakistani grouping `Rs. 1,00,000`, international grouping, compact `Rs. 1.5 Lac` / `Cr` / `Arab` / `K` (Urdu: لاکھ / کروڑ), 0–2 decimal places, negative and plus signs, privacy mask. Integer-only, independent of device locale.
- Double-entry ledger: chart of accounts (banks, savings, cash, wallets, cards, loan receivables and payables, categories with subcategories, opening-balance equity), balanced-entry validation, duplicate-ID rejection (idempotent sync), archive / recycle bin / restore / permanent delete, safe category reassignment, refusal to remove accounts with history, archived accounts refuse new activity.
- `TransactionFactory`: all 11 transaction types plus opening balances, each mapped to explicit postings.
- `FinancialSummary`: income and expenses by period and account, category breakdowns with roll-up, budget spending, available balance, card outstanding, available credit and utilization, net worth by kind, reconciliation (never auto-adjusts), daily balance history.
- Periods: Today, This Week (Monday start), This/Last Month, This/Last Year, custom inclusive ranges, configurable financial year (Pakistan default 1 July, label “FY 2025-26”), previous-period comparisons.
- Default categories from Part 9 plus Interest Received, Interest Paid and Bank Charges, with fixed IDs so two devices never seed duplicates.

**App layer (`App/`) — written, syntax-checked, not yet compiled**
- SwiftData schema v1 (accounts, transactions, postings) designed for CloudKit, with a `SchemaMigrationPlan` ready for v2.
- `LedgerStore`: validates every change in the engine before writing; rolls back on save failure; maps records ⇄ engine types.
- Local store in Application Support with iOS `complete` file protection.
- Design system: adaptive light/dark palette, spacing, radii, typography (Noto Nastaliq Urdu for Urdu), card style, primary button, `AmountText` (formatter + negative styling + privacy mask with 5-second tap-to-reveal), section header, empty states.
- Navigation: 5 bottom tabs with floating Quick Add (+) on iPhone; sidebar with toolbar Quick Add on iPad and Mac; More menu with all 10 destinations.
- Localization: in-app English ⇄ Urdu switch with RTL layout; string catalog with Urdu for every interface string and default category name. Amounts stay left-to-right inside RTL.
- Settings: language, theme (automatic/light/dark), digit grouping, amount style, decimal places, financial year, privacy mode.
- Working screens on real data only: dashboard headline totals with period picker, transaction list, accounts with live balances, and welcome screen. No sample or hardcoded figures.

## Tests

| Suite | Where | Result |
|---|---|---|
| `MyFinanceCoreTests` (53 tests: money, formatter, 30 accounting-rule tests, periods) | Swift 6.1.3, Linux | **53 passed, 0 failed, 0 compiler warnings** |
| App sources | `swiftc -parse` on Linux | Syntax OK (type-checking needs Apple SDKs) |
| `App/Tests/LedgerStoreTests` (database create/read/update/archive/delete/restore, idempotent seeding, failed writes leave no records) | Needs Xcode | **Not run yet** |

## Known issues and what is not in Phase 1

- The SwiftUI app has never been compiled. Expect a few compile fixes on the first Xcode build; please send me the errors (or link your Mac) and I’ll fix them.
- Quick Add actions and the More screens open an honest “scheduled for phase N” page until their phase is built. Transaction entry with the confirmation screen is Phase 3.
- Urdu translations were written by me and should be reviewed by a native speaker.
- No app icon artwork yet (asset slot exists).
- The ledger is held in memory, which is fine for years of personal transactions; it will be revisited in Phase 10 performance work.

## Ready for Phase 2?

The engine is ready. The app layer is ready pending its first Xcode build.
