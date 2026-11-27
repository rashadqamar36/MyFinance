# Phase 4 Report — Credit Cards

## Objective
Card management, credit limits, purchases, payments, statements, installment plans and payment reminders (Parts 7, 8, 19).

## Completed functionality

**Engine (`MyFinanceCore/CreditCards`) — built and tested**
- `CreditCardProfile`: bank, network (Visa, Mastercard, UnionPay, PayPak, Amex), last four digits only, limit, statement day (1–28), due days after the statement, minimum payment rule (percentage with a floor, never more than the balance), colour, and status (active, blocked, closed). The outstanding balance is never stored; it always comes from the ledger.
- `BillingCycle`: the statement day is the last day of its cycle, with correct month and year rollover and a due date.
- `CardStatement`: previous balance, charges, payments and credits, statement balance, minimum due, payments since the statement, remaining due, and status (nothing due, paid in full, minimum paid, partly paid, unpaid, overdue the day after the due date).
- `CreditCardService`: position (outstanding, available credit, which can go negative when over the limit, and utilisation), latest and current-cycle statements, 12-month statement history, payment history, spending by category for one card, and totals across all cards.
- `InstallmentPlan`: interest-free, flat-rate and reducing-balance (amortised) schedules using only Decimal arithmetic. Principal always sums exactly to the purchase, with the last installment absorbing rounding. A processing fee is billed with the first installment, and due dates clamp to month end.
- `InstallmentPlanStatus`: installments paid (from payments linked to the plan), remaining, outstanding principal, interest and fees paid, missed installments, and the next installment due.
- `EarlySettlementQuote`: outstanding principal plus overdue interest and fees, plus the bank charge you enter (a percentage, a fixed amount, or both), interest avoided, and the assumptions written out in full.
- `CardReminderPlanner`: reminders a number of days before the due date at a chosen hour. A statement paid in full gets no reminder, and missed installments get an alert.

**Accounting (no double counting)**
- The card purchase is the expense. A card payment only moves money from the bank to the card.
- An installment plan's purchase is recorded once, on the card. Each installment payment reduces the card balance by its principal, and only its interest and fees are new expenses. A test confirms total expenses equal the purchase plus interest plus fees.

**App layer — written, syntax-checked, not yet compiled**
- Credit Cards screen (More → Credit Cards): totals across cards and card faces showing the gradient, bank, network, chip, masked number, outstanding and a utilisation bar.
- Add or edit card: the amount owed today is recorded as an opening balance, not an expense.
- Card details: credit position, latest statement with status badge, **Pay card** (opens Quick Entry with the amount still due), the unbilled current cycle, statement history with full statement pages, payment history, this month's spending by category, and installment plans.
- Installment plans: a new-plan form with a live preview (monthly amount, total interest, total cost) and an option to record the purchase on the card. The plan page shows a schedule with paid, missed and upcoming markers, a **Pay installment N** button (prefilled with principal, interest and fees), an early-settlement estimate, and close or reopen.
- Notifications: card due-date and installment reminders are rescheduled each time the app opens. Notifications never include amounts, because they show on the lock screen. They are capped to stay within iOS's limit of 64 pending notifications.
- Database schema v3 adds card details and installment plans, with a lightweight V2→V3 migration.
- Urdu for all new strings (389 strings in total).

## Tests

| Suite | Where | Result |
|---|---|---|
| `MyFinanceCoreTests`: 101 tests, 12 new (profile validation, minimum payment, cycle boundaries, statement status from unpaid through partly paid, overdue, minimum paid and paid in full, utilisation, over-limit, payment history, card report, reminders, interest-free, flat and reducing schedules, plan status, missed installments, no double-counted expense, early settlement) | Swift 6.1.3, Linux | **101 passed, 0 failed** |
| App sources | `swiftc -parse` | Syntax OK |
| `App/Tests` (now including the V1→V3 migration) | GitHub Actions macOS | **Not run yet** (needs the GitHub repository) |

## Known issues
- The app has still never been compiled.
- Installment progress counts only payments recorded with **Pay installment** (linked to the plan). A plain card bill payment does not advance a plan.
- Reminder timing is fixed at 3 days before and on the due day, at 10 AM. Configurable notification preferences arrive with Phase 9.
- Card statements use the statement day you enter. Banks that close on business days may differ by a day.
