# Phase 2 Report — Security and Onboarding

## Objective
PIN, Face ID, app lock, privacy mode and the first-use setup wizard (Part 20, Part 28).

## Completed functionality

**Security engine (`MyFinanceCore/Security`) — built and tested**
- PIN rules: 4–6 ASCII digits; rejects repeated digits (1111), straight runs up or down (1234, 9876) and common PINs.
- PIN storage: only a salted hash is kept (`StoredPINCredential`: 16-byte random salt, PBKDF2-HMAC-SHA256, 600,000 iterations). Constant-time comparison.
- Wrong-attempt protection: 5 free attempts, then lockouts of 30 s, 1 min, 5 min, 15 min, then 1 hour each. During a lockout the PIN is not evaluated at all, so even the right PIN is refused. The attempt counter is saved before the result is shown, so killing the app does not reset it.
- Auto-lock policy: immediately / 30 s / 1 / 5 / 15 min after leaving the app; inactivity session timeout; a cold start or a clock moved backwards always locks.
- Privacy options: hide balances and amounts, app-switcher cover, reveal duration (1–60 s), protection for sensitive sections.

**Setup wizard engine (`MyFinanceCore/Onboarding`) — built and tested**
- All 12 steps in the spec order. Only “Create PIN” is required; every other step can be skipped and is listed for later. Back, resume after relaunch, and hiding Face ID on devices without biometrics.

**App layer — written, syntax-checked, not yet compiled**
- `Keychain`: items are `WhenUnlockedThisDeviceOnly` (never leave the device, never restored to another device).
- `PBKDF2Hasher`: CommonCrypto PBKDF2-HMAC-SHA256 with `SecRandomCopyBytes` salts; hashing runs off the main thread.
- `AppLockController`: PIN unlock, Face ID / Touch ID via LocalAuthentication with PIN fallback, lock on return to foreground per auto-lock setting, inactivity timeout, re-authentication before changing Face ID or the PIN.
- Lock screen with PIN pad, lockout countdown, wrong-PIN feedback and automatic Face ID prompt.
- App-switcher privacy cover whenever the app is not active. The app does not claim to block screenshots (iOS does not allow it).
- Setup wizard screens: PIN creation, Face ID, profile and language, financial preferences, bank and wallet accounts, opening balances (posted against Opening Balance, never income), cash, credit cards with current amount owed, category on/off, notification permission, default dashboard period. Monthly budgets point to Phase 5, where the budget module is built. Every record is one the user typed.
- Settings: Security section (Face ID, auto-lock, change PIN, lock now) and extended Privacy section.
- Urdu translations for every new string (185 strings total).

## Tests

| Suite | Where | Result |
|---|---|---|
| `MyFinanceCoreTests` (68 tests; 15 new: PIN rules, credentials, lockout escalation, auto-lock, wizard) | Swift 6.1.3, Linux | **68 passed, 0 failed** |
| App sources | `swiftc -parse` | Syntax OK |
| `App/Tests` (database, PBKDF2 known-answer vectors, Keychain) | GitHub Actions macOS | **Not run yet** (needs the GitHub repository) |

## Known issues
- Not compiled yet. The first macOS CI run will likely need a few compile fixes.
- “Change PIN” confirms identity with the device passcode / Face ID; asking for the current app PIN instead is a small follow-up.
- Face ID can only be truly tested on a physical device.
- UI tests (onboarding, lock) are planned once the app compiles.
