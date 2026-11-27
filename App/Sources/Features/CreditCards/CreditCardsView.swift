import SwiftUI
import MyFinanceCore

/// Credit card management (Part 7).
struct CreditCardsView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.tr) private var tr
    @State private var showAdd = false

    var body: some View {
        let cards = store.ledger.accounts(ofKinds: [.creditCard], includeArchived: true)
        let service = CreditCardService(ledger: store.ledger, calendar: .current)
        let profiles = cards.compactMap { store.cardProfiles[$0.id] }
        ScrollView {
            VStack(spacing: DS.Spacing.l) {
                if cards.isEmpty {
                    EmptyStateView(systemImage: "creditcard", titleKey: "No credit cards yet",
                                   messageKey: "Add a card to track its limit, statements, payments and installments.")
                } else {
                    if !profiles.isEmpty {
                        let total = service.portfolio(profiles)
                        HStack(spacing: DS.Spacing.m) {
                            stat("Total outstanding", AmountText(money: total.outstanding, tone: .liability, font: .headline.monospacedDigit()))
                            stat("Available credit", AmountText(money: total.availableCredit, font: .headline.monospacedDigit()))
                            stat("Utilization", Text(percent(total.utilizationPercent)).font(.headline))
                        }
                    }
                    ForEach(cards) { card in
                        NavigationLink(value: CardRoute(id: card.id)) {
                            CardVisual(name: card.name, profile: store.cardProfiles[card.id], outstanding: store.ledger.balance(of: card.id))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(DS.Spacing.l)
        }
        .background(DS.Palette.background)
        .navigationTitle(tr("Credit Cards"))
        .navigationDestination(for: CardRoute.self) { CardDetailView(cardID: $0.id) }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showAdd = true } label: { Label(tr("Add Card"), systemImage: "plus") }.accessibilityIdentifier("addCardButton")
            }
        }
        .sheet(isPresented: $showAdd) { CardEditorView(cardID: nil) }
    }

    private func stat<V: View>(_ key: String, _ value: V) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) { L(key).font(.caption).foregroundStyle(DS.Palette.textSecondary); value }.card()
    }
}

struct CardRoute: Hashable { let id: UUID }

func percent(_ value: Decimal?) -> String {
    guard let value else { return "—" }
    return "\(NSDecimalNumber(decimal: value).stringValue)%"
}

/// A premium card face: gradient, bank, network, masked number, outstanding and utilisation.
struct CardVisual: View {
    @Environment(\.tr) private var tr
    let name: String
    let profile: CreditCardProfile?
    let outstanding: Money

    var body: some View {
        let base = Color(hexString: profile?.colorHex ?? "#1E293B")
        let position = profile.map { CreditCardPosition(outstanding: outstanding, limit: $0.creditLimit) }
        VStack(alignment: .leading, spacing: DS.Spacing.m) {
            HStack {
                Text(profile?.bankName.isEmpty == false ? profile!.bankName : name).font(.headline)
                Spacer()
                Text(networkLabel(profile?.network)).font(.subheadline.weight(.heavy)).italic()
            }
            Image(systemName: "simcard.fill").font(.title2).foregroundStyle(.yellow.opacity(0.85))
            Text(profile?.maskedNumber.isEmpty == false ? profile!.maskedNumber : name)
                .font(.title3.monospaced()).tracking(2)
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("Outstanding")).font(.caption2).opacity(0.8)
                    AmountText(money: outstanding, tone: .neutral, font: .headline.monospacedDigit()).foregroundStyle(.white)
                }
                Spacer()
                if let position, let u = position.utilizationPercent {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(tr("Utilization")).font(.caption2).opacity(0.8)
                        Text(percent(u)).font(.headline)
                    }
                }
                if profile?.status == .blocked || profile?.status == .closed {
                    Text(tr(profile?.status == .blocked ? "Blocked" : "Closed")).font(.caption.bold()).padding(4).background(.black.opacity(0.3), in: Capsule())
                }
            }
            if let position, position.limit.isPositive {
                UtilizationBar(fraction: position.utilizationPercent.map { NSDecimalNumber(decimal: $0 / 100).doubleValue } ?? 0)
            }
        }
        .foregroundStyle(.white)
        .padding(DS.Spacing.l)
        .aspectRatio(1.586, contentMode: .fit) // ISO card proportions
        .frame(maxWidth: 420)
        .background(LinearGradient(colors: [base, base.opacity(0.65)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: DS.Radius.large, style: .continuous))
        .shadow(color: base.opacity(0.35), radius: 14, x: 0, y: 8)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .combine)
    }

    private func networkLabel(_ n: CardNetwork?) -> String {
        switch n {
        case .visa?: return "VISA"
        case .mastercard?: return "Mastercard"
        case .unionPay?: return "UnionPay"
        case .payPak?: return "PayPak"
        case .amex?: return "AMEX"
        default: return ""
        }
    }
}

/// Display only: utilisation shown as a bar (a ratio, never money).
struct UtilizationBar: View {
    let fraction: Double
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25))
                Capsule().fill(fraction > 0.8 ? Color.red : (fraction > 0.5 ? Color.orange : Color.green))
                    .frame(width: geo.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 6)
    }
}

/// Add a card, or edit an existing card's details.
struct CardEditorView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.tr) private var tr
    let cardID: UUID?
    @State private var name = ""
    @State private var profile = CreditCardProfile(cardAccountID: UUID(), creditLimit: .zero, statementDay: 15)
    @State private var limitText = ""
    @State private var owedText = ""
    @State private var minPercentText = "5"
    @State private var minFloorText = "500"
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(tr("Card name"), text: $name).disabled(cardID != nil)
                    TextField(tr("Bank name"), text: $profile.bankName)
                    Picker(tr("Card type"), selection: $profile.network) {
                        ForEach(CardNetwork.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    TextField(tr("Last four digits"), text: $profile.lastFour)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                    Picker(tr("Card status"), selection: $profile.status) {
                        Text(tr("Active")).tag(CardStatus.active)
                        Text(tr("Blocked")).tag(CardStatus.blocked)
                        Text(tr("Closed")).tag(CardStatus.closed)
                    }
                }
                Section(tr("Limit and billing")) {
                    TextField(tr("Credit limit"), text: $limitText)
                    Stepper(value: $profile.statementDay, in: 1...28) { Text("\(tr("Statement date")): \(profile.statementDay)") }
                    Stepper(value: $profile.dueAfterDays, in: 0...60) { Text("\(tr("Payment due (days after statement)")): \(profile.dueAfterDays)") }
                    TextField(tr("Minimum payment %"), text: $minPercentText)
                    TextField(tr("Minimum payment at least"), text: $minFloorText)
                }
                if cardID == nil {
                    Section(footer: Text(tr("What you owe today is recorded as an opening balance, not as an expense."))) {
                        TextField(tr("Amount currently owed"), text: $owedText)
                    }
                }
                Section(tr("Card color")) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(["#1E293B", "#1E4FD8", "#7C3AED", "#0F8A5F", "#B91C1C", "#B45309", "#0E7490", "#831843"], id: \.self) { hex in
                                Circle().fill(Color(hexString: hex)).frame(width: 30, height: 30)
                                    .overlay(Circle().stroke(Color.primary, lineWidth: profile.colorHex == hex ? 2 : 0))
                                    .onTapGesture { profile.colorHex = hex }
                            }
                        }
                    }
                }
                if let problem { Text(problem).foregroundStyle(DS.Palette.expense) }
            }
            .navigationTitle(tr(cardID == nil ? "Add Card" : "Edit Card"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("Save")) { save() }.disabled(cardID == nil && name.isEmpty) }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard let cardID else { return }
        name = store.ledger.accounts[cardID]?.name ?? ""
        profile = store.cardProfiles[cardID] ?? CreditCardProfile(cardAccountID: cardID, creditLimit: .zero, statementDay: 15)
        limitText = QuickEntryView.plain(profile.creditLimit)
        minPercentText = "\(profile.minimumPayment.percent)"
        minFloorText = QuickEntryView.plain(profile.minimumPayment.floor)
    }

    private func save() {
        guard let limit = Money(parsing: limitText) else { problem = tr("Enter the credit limit as a number."); return }
        var p = profile
        p.creditLimit = limit
        p.minimumPayment = MinimumPaymentRule(percent: Decimal(string: minPercentText) ?? 5, floor: Money(parsing: minFloorText) ?? .zero)
        do {
            if let cardID {
                p.cardAccountID = cardID
                try store.saveCardProfile(p)
            } else {
                let owed = owedText.isEmpty ? Money.zero : (Money(parsing: owedText) ?? .zero)
                try store.addCard(name: name.trimmingCharacters(in: .whitespaces), profile: p, owedNow: owed)
            }
            dismiss()
        } catch CreditCardProfile.ProfileError.invalidLastFour {
            problem = tr("Enter exactly four digits, or leave it empty.")
        } catch {
            problem = error.localizedDescription
        }
    }
}
