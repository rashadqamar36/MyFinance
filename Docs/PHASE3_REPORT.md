# Phase 3 Report — Accounts and Transactions

## Objective
Bank, cash and wallet accounts with opening balances; income, expenses and transfers (and every other transaction type) through Smart Quick Entry with a confirmation screen; transaction history with search and filters; attachments (Parts 5, 6, 17, 18).

## Completed functionality

**Engine (`MyFinanceCore/Transactions`) — built and tested**
- `TransactionDraft`: one form model for all 11 transaction types. It validates required fields, requires split lines to add up exactly to the total, and builds the entry through the accounting rules. Saved transactions turn back into drafts for editing, keeping their ID and archived state.
- `TransactionConfirmation`: the data shown on the confirmation screen (type, amount, category, account, date and time, description, plus interest, fees and total).
- `Calculator`: keypad expressions with exact decimals and normal precedence. Supports + − × ÷, and % as in `2000 − 10% = 1800`. A trailing operator is ignored while typing, and dividing by zero gives an error.
- `EntryAssistant`: smart category suggestions (matching past descriptions first, then frequent and recent; archived categories never suggested), recently used accounts, and description autocomplete.
- `TransactionFilter`: search (case and accent insensitive, across description, notes and tags), date range, minimum and maximum amount, category (including subcategories), account, type, show archived, and reset. Opening balances and the recycle bin are never listed.
- `AccountStatement`: opening balance, each transaction with its effect and the running balance, closing balance, and total in and out. Cards show the amount owed.

**App layer — written, syntax-checked, not yet compiled**
- Smart Quick Entry: type picker, calculator keypad with live PKR result, date and time (backdated and future dates allowed), recent-account chips, suggested-category chips, category and subcategory picker, split editor with an "unallocated" warning, description autocomplete, payment method, tags, notes, and creating a person inline for loans. Interest and fees are shown for loan repayments and installments. **Review** opens the confirmation screen; nothing is saved until **Confirm and Save**.
- Attachments: photos (Photos picker), camera receipt scanning (VisionKit, iPhone and iPad), and PDFs or files. Files are stored with complete file protection and named by UUID, with a SHA-256 recorded for backup checks. Preview uses Quick Look, and attachments can be removed or replaced.
- Transaction details: the accounting effect on each account, edit, archive and unarchive, move to the recycle bin, restore, and permanent delete with confirmation (which also deletes attachments).
- History: search bar, filter sheet, result count, clear filters.
- Accounts: add and edit (name, bank, type, description, colour, icon, opening balance as of a date), archive and restore, show archived. The detail screen has current and opening balance, income and expenses per period, balance-history chart (hidden in privacy mode), statement with running balance, and reconciliation (difference only, never an automatic adjustment).
- Database schema v2 adds attachments, with a lightweight V1→V2 migration.
- Urdu for all new strings (291 strings in total).

## Tests

| Suite | Where | Result |
|---|---|---|
| `MyFinanceCoreTests`: 89 tests, 21 new (calculator, every draft type with edit round-trip, split mismatch, missing fields, backdated and future dates, filters, suggestions, recent accounts, statements, account-wise totals) | Swift 6.1.3, Linux | **89 passed, 0 failed** |
| App sources | `swiftc -parse` | Syntax OK |
| `App/Tests`: database, migration V1→V2, attachments, PBKDF2, Keychain | GitHub Actions macOS | **Not run yet** (needs the GitHub repository) |

## Known issues
- The app has still never been compiled. The first Mac build will surface compile errors to fix.
- Refunds are not yet linked to a specific original expense from the UI. The engine supports it, and it will be added with a "Refund this" button on expense details.
- Category management screens (add, rename, colours, icons) belong to Phase 5. Categories can be turned on or off in setup.
- UI tests are planned once the app compiles.
