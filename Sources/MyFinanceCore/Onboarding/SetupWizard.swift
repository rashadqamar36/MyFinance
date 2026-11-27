import Foundation

/// The first-use setup wizard (Part 28).
public enum SetupStep: Int, CaseIterable, Codable, Sendable {
    case createPIN = 1
    case enableFaceID
    case profile
    case financialPreferences
    case bankAccounts
    case openingBalances
    case cashBalance
    case creditCards
    case categories
    case monthlyBudgets
    case notifications
    case dashboard

    /// Only the PIN is required; everything else can be skipped and done later.
    public var isRequired: Bool { self == .createPIN }

    public var titleKey: String {
        switch self {
        case .createPIN: return "Create PIN"
        case .enableFaceID: return "Enable Face ID"
        case .profile: return "Personal Profile"
        case .financialPreferences: return "Financial Preferences"
        case .bankAccounts: return "Add Bank Accounts"
        case .openingBalances: return "Opening Balances"
        case .cashBalance: return "Cash Balance"
        case .creditCards: return "Add Credit Cards"
        case .categories: return "Categories"
        case .monthlyBudgets: return "Monthly Budgets"
        case .notifications: return "Notifications"
        case .dashboard: return "Customize Dashboard"
        }
    }
}

public enum StepOutcome: String, Codable, Sendable {
    case completed, skipped
}

/// Wizard progress. Persisted so the wizard resumes where the user left off.
public struct SetupWizardState: Codable, Equatable, Sendable {
    public private(set) var current: SetupStep
    public private(set) var outcomes: [SetupStep: StepOutcome]
    /// Steps that do not apply (e.g. Face ID on a device without biometrics).
    public var unavailable: Set<SetupStep>

    public enum WizardError: Error, Equatable, Sendable {
        case cannotSkipRequiredStep(SetupStep)
        case requiredStepIncomplete(SetupStep)
    }

    public init(unavailable: Set<SetupStep> = []) {
        self.current = .createPIN
        self.outcomes = [:]
        self.unavailable = unavailable
    }

    public var visibleSteps: [SetupStep] { SetupStep.allCases.filter { !unavailable.contains($0) } }

    /// "Step 3 of 12"
    public var position: (index: Int, total: Int) {
        ((visibleSteps.firstIndex(of: current) ?? 0) + 1, visibleSteps.count)
    }

    public var isFinished: Bool { outcomes.count == visibleSteps.count }

    /// Steps skipped during setup, offered later from Settings.
    public var skippedSteps: [SetupStep] { visibleSteps.filter { outcomes[$0] == .skipped } }

    public mutating func complete() { record(.completed) }

    public mutating func skip() throws {
        guard !current.isRequired else { throw WizardError.cannotSkipRequiredStep(current) }
        record(.skipped)
    }

    /// Go back one step to change an answer.
    public mutating func back() {
        let steps = visibleSteps
        guard let i = steps.firstIndex(of: current), i > 0 else { return }
        current = steps[i - 1]
    }

    /// Jump to a later step only once every required step before it is done.
    public mutating func go(to step: SetupStep) throws {
        for s in visibleSteps where s.rawValue < step.rawValue && s.isRequired && outcomes[s] != .completed {
            throw WizardError.requiredStepIncomplete(s)
        }
        current = step
    }

    private mutating func record(_ outcome: StepOutcome) {
        outcomes[current] = outcome
        let steps = visibleSteps
        if let next = steps.first(where: { $0.rawValue > current.rawValue && outcomes[$0] == nil }) ?? steps.first(where: { outcomes[$0] == nil }) {
            current = next
        }
    }
}
