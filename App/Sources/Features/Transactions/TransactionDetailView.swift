import SwiftUI
import QuickLook
import MyFinanceCore

/// Transaction details with edit, archive, delete (to recycle bin), restore and attachments.
struct TransactionDetailView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.tr) private var tr
    let transactionID: UUID
    @State private var editing: TransactionDraft?
    @State private var confirmDelete = false
    @State private var previewURL: URL?
    @State private var problem: String?
    @State private var attachmentsVersion = 0

    var body: some View {
        if let tx = store.ledger.transactions[transactionID] {
            let attachments = AttachmentStore(context: store.modelContext)
            let files = attachments.attachments(for: tx.id)
            List {
                Section {
                    HStack { Spacer(); AmountText(money: tx.displayAmount, tone: tx.kind.amountTone, font: .largeTitle.bold().monospacedDigit()); Spacer() }
                    row("Type", tr(tx.kind.titleKey))
                    row("Date and time", tx.date.formatted(date: .long, time: .shortened))
                    if !tx.description.isEmpty { row("Description", tx.description) }
                    if let method = tx.paymentMethod { row("Payment method", method) }
                    if !tx.tags.isEmpty { row("Tags", tx.tags.joined(separator: ", ")) }
                    if !tx.notes.isEmpty { row("Notes", tx.notes) }
                    if tx.state == .archived { row("Status", tr("Archived")) }
                    if tx.state == .deleted { row("Status", tr("In recycle bin")) }
                }
                Section(tr("Accounting effect")) {
                    ForEach(Array(tx.postings.enumerated()), id: \.offset) { _, p in
                        let a = store.ledger.accounts[p.accountID]
                        HStack {
                            Text(a.map { $0.isSystem ? tr($0.name) : $0.name } ?? "")
                            Spacer()
                            AmountText(money: effect(p, a), tone: .signed)
                        }
                    }
                }
                Section(tr("Attachments")) {
                    if files.isEmpty { Text(tr("No attachments")).foregroundStyle(DS.Palette.textSecondary) }
                    ForEach(files) { file in
                        Button { previewURL = attachments.url(for: file) } label: {
                            Label(file.fileName, systemImage: file.fileExtension == "pdf" ? "doc.richtext" : "photo")
                        }
                        .swipeActions {
                            Button(tr("Remove"), role: .destructive) { try? attachments.remove(file); attachmentsVersion += 1 }
                        }
                    }
                }
                .id(attachmentsVersion)
                if let problem { Text(problem).foregroundStyle(DS.Palette.expense) }
                Section {
                    if tx.state == .deleted {
                        Button(tr("Restore")) { set(.active) }
                        Button(tr("Delete permanently"), role: .destructive) { confirmDelete = true }
                    } else {
                        if tx.kind != .openingBalance, let draft = TransactionDraft.from(tx, ledger: store.ledger) {
                            Button(tr("Edit")) { editing = draft }.accessibilityIdentifier("editTransaction")
                        }
                        Button(tx.state == .archived ? tr("Unarchive") : tr("Archive")) { set(tx.state == .archived ? .active : .archived) }
                        Button(tr("Move to recycle bin"), role: .destructive) { set(.deleted); dismiss() }
                    }
                }
            }
            .navigationTitle(tx.description.isEmpty ? tr(tx.kind.titleKey) : tx.description)
            .sheet(item: Binding(get: { editing.map(DraftBox.init) }, set: { editing = $0?.draft })) { box in
                QuickEntryView(editing: box.draft)
            }
            .quickLookPreview($previewURL)
            .confirmationDialog(tr("Delete this transaction permanently? This cannot be undone."), isPresented: $confirmDelete, titleVisibility: .visible) {
                Button(tr("Delete permanently"), role: .destructive) {
                    do { try store.purge(tx.id); dismiss() } catch { problem = error.localizedDescription }
                }
            }
        } else {
            EmptyStateView(systemImage: "questionmark", titleKey: "Transaction not found", messageKey: "")
        }
    }

    private func effect(_ p: Posting, _ a: LedgerAccount?) -> Money {
        guard let a else { return p.amount }
        return a.accountClass.isDebitNormal ? p.amount : -p.amount
    }

    private func set(_ state: TransactionState) {
        do { try store.setState(state, transactionID: transactionID) } catch { problem = error.localizedDescription }
    }

    private func row(_ key: String, _ value: String) -> some View {
        HStack(alignment: .top) { Text(tr(key)).foregroundStyle(DS.Palette.textSecondary); Spacer(); Text(value).multilineTextAlignment(.trailing) }
    }
}

private struct DraftBox: Identifiable {
    let draft: TransactionDraft
    var id: UUID { draft.id }
}
