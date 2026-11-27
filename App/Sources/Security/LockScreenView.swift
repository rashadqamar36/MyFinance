import SwiftUI
import LocalAuthentication
import MyFinanceCore

/// Full-screen lock with a PIN pad and Face ID button.
struct LockScreenView: View {
    @Environment(AppLockController.self) private var lock
    @Environment(\.tr) private var tr
    @State private var entered = ""
    @State private var shake = false
    @State private var now = Date()
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private let maxLength = 6

    var body: some View {
        let lockedFor = Int(lock.attemptState.remainingLockout(now: now).rounded(.up))
        VStack(spacing: DS.Spacing.xl) {
            Spacer()
            Image(systemName: "lock.fill").font(.system(size: 40)).foregroundStyle(DS.Palette.brand)
            Text("MyFinance").font(.title.bold())
            Text(statusText(lockedFor: lockedFor))
                .font(.subheadline)
                .foregroundStyle(lockedFor > 0 || isWrong ? DS.Palette.expense : DS.Palette.textSecondary)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("lockStatus")
            HStack(spacing: DS.Spacing.m) {
                ForEach(0..<max(4, entered.count), id: \.self) { i in
                    Circle()
                        .fill(i < entered.count ? DS.Palette.brand : DS.Palette.separator)
                        .frame(width: 14, height: 14)
                }
            }
            .offset(x: shake ? -8 : 0)
            .animation(.default.repeatCount(3, autoreverses: true).speed(4), value: shake)
            Spacer()
            PINPad(disabled: lockedFor > 0,
                   showsBiometrics: lock.biometricsEnabled && lock.biometryType != .none,
                   biometryType: lock.biometryType,
                   onDigit: append, onDelete: { if !entered.isEmpty { entered.removeLast() } },
                   onBiometrics: { Task { await lock.unlockWithBiometrics(reason: tr("Unlock MyFinance")) } })
            Button(tr("Unlock")) { submit() }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(entered.count < 4 || lockedFor > 0)
                .padding(.horizontal, DS.Spacing.xl)
                .accessibilityIdentifier("unlockButton")
        }
        .padding(.bottom, DS.Spacing.xl)
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DS.Palette.background)
        .environment(\.layoutDirection, .leftToRight) // keypad keeps phone-keypad order in Urdu
        .onReceive(timer) { now = $0 }
        .task {
            if lock.biometricsEnabled { await lock.unlockWithBiometrics(reason: tr("Unlock MyFinance")) }
        }
    }

    private var isWrong: Bool { if case .wrongPIN = lock.lastResult { return true } else { return false } }

    private func statusText(lockedFor: Int) -> String {
        if lockedFor > 0 { return String(format: tr("Too many attempts. Try again in %d seconds."), lockedFor) }
        if case let .wrongPIN(left)? = lock.lastResult {
            return left > 0 ? String(format: tr("Wrong PIN. %d attempts left before a timeout."), left) : tr("Wrong PIN.")
        }
        return tr("Enter your PIN")
    }

    private func append(_ digit: Int) {
        guard entered.count < maxLength else { return }
        entered.append(String(digit))
    }

    private func submit() {
        let pin = entered
        entered = ""
        Task {
            await lock.unlock(withPIN: pin)
            if lock.isLocked { shake.toggle() }
        }
    }
}

struct PINPad: View {
    var disabled: Bool
    var showsBiometrics: Bool
    var biometryType: LABiometryType
    var onDigit: (Int) -> Void
    var onDelete: () -> Void
    var onBiometrics: () -> Void

    var body: some View {
        Grid(horizontalSpacing: DS.Spacing.xl, verticalSpacing: DS.Spacing.l) {
            ForEach([[1, 2, 3], [4, 5, 6], [7, 8, 9]], id: \.self) { row in
                GridRow { ForEach(row, id: \.self) { d in key(String(d)) { onDigit(d) } } }
            }
            GridRow {
                if showsBiometrics {
                    keyImage(biometryType == .touchID ? "touchid" : "faceid", action: onBiometrics)
                        .accessibilityLabel("Face ID")
                } else {
                    Color.clear.frame(width: 72, height: 72)
                }
                key("0") { onDigit(0) }
                keyImage("delete.left", action: onDelete).accessibilityLabel("Delete")
            }
        }
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
    }

    private func key(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.title.weight(.medium)).frame(width: 72, height: 72)
                .background(DS.Palette.surfaceRaised, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("pinKey\(label)")
    }

    private func keyImage(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.title2).frame(width: 72, height: 72)
        }
        .buttonStyle(.plain)
    }
}

/// Covers the app in the app switcher and whenever it is not active, so balances
/// are not visible in the multitasking snapshot. iOS does not allow blocking
/// screenshots themselves; this is the practical protection available.
struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            VStack(spacing: DS.Spacing.s) {
                Image(systemName: "lock.shield.fill").font(.system(size: 44)).foregroundStyle(DS.Palette.brand)
                Text("MyFinance").font(.headline)
            }
        }
        .ignoresSafeArea()
    }
}
