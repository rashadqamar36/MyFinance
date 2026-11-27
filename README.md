# MyFinance

_Your Money. Your Control._

A native, offline-first personal finance app for iPhone, iPad and Mac, in Pakistani Rupees, in English and Urdu.

- Technical plan: [Docs/IMPLEMENTATION_PLAN.md](Docs/IMPLEMENTATION_PLAN.md)
- Latest phase report: [Docs/PHASE1_REPORT.md](Docs/PHASE1_REPORT.md)

## Build on a Mac

Requirements: macOS 14+, Xcode 16+, [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
cd MyFinance
xcodegen generate          # creates MyFinance.xcodeproj from project.yml
open MyFinance.xcodeproj
```

1. Select the **MyFinance** target → Signing & Capabilities → choose your Team (and change the bundle ID prefix in `project.yml` if you like).
2. Pick an iPhone simulator, or your own iPhone, and press Run.
3. Press ⌘U to run all tests (engine tests and database tests).

## Run the engine tests anywhere

The financial engine has no Apple-only dependencies:

```sh
swift test                                  # on a Mac with Xcode, or Linux with Swift 5.9+
# or, with Docker:
docker run --rm -v "$PWD":/src -w /src swift:6.1-noble swift test
```

## Layout

- `Sources/MyFinanceCore` — money, PKR formatting, double-entry ledger, accounting rules, reports, periods
- `Tests/MyFinanceCoreTests` — engine tests (one or more per accounting rule)
- `App/` — SwiftUI app, SwiftData persistence, design system, localization
- `project.yml` — Xcode project definition
