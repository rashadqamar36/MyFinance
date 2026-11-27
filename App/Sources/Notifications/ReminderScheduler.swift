import Foundation
import UserNotifications
import MyFinanceCore

/// Schedules local notifications for card due dates and installments (Part 19).
/// iOS keeps at most 64 pending notifications per app, so the soonest are kept.
@MainActor
enum ReminderScheduler {
    static let prefix = "myfinance.card."
    static let maxPending = 48 // leave room for other reminder types added in later phases

    static func reschedule(store: LedgerStore, language: Localizer, daysBefore: [Int] = [3, 0], hour: Int = 10) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }

        let now = Date()
        let calendar = Calendar.current
        let service = CreditCardService(ledger: store.ledger, calendar: calendar)
        var reminders: [CardReminderPlanner.Reminder] = []
        for profile in store.cardProfiles.values {
            let statement = service.latestStatement(profile, now: now)
            reminders += CardReminderPlanner.cardReminders(profile: profile, statement: statement, daysBefore: daysBefore, hour: hour, now: now, calendar: calendar)
        }
        for plan in store.installmentPlans where !plan.isClosed {
            let status = InstallmentPlanStatus(plan: plan, ledger: store.ledger, now: now, calendar: calendar)
            reminders += CardReminderPlanner.installmentReminders(plan: plan, status: status, daysBefore: daysBefore.first ?? 2, hour: hour, now: now, calendar: calendar)
        }
        reminders.sort { $0.fireDate < $1.fireDate }

        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)

        for reminder in reminders.prefix(maxPending) {
            let content = UNMutableNotificationContent()
            // No amounts in notifications: they appear on the lock screen.
            switch reminder.kind {
            case .cardPaymentDue:
                content.title = language("Credit card payment due")
                content.body = String(format: language("%@ is due on %@."), store.ledger.accounts[reminder.relatedID]?.name ?? "", reminder.dueDate.formatted(date: .abbreviated, time: .omitted))
            case .installmentDue:
                content.title = language("Installment due")
                content.body = String(format: language("%@ is due on %@."), store.installmentPlans.first { $0.id == reminder.relatedID }?.title ?? "", reminder.dueDate.formatted(date: .abbreviated, time: .omitted))
            case .installmentMissed:
                content.title = language("Missed installment")
                content.body = String(format: language("An installment for %@ is past its due date."), store.installmentPlans.first { $0.id == reminder.relatedID }?.title ?? "")
            }
            content.sound = .default
            let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.fireDate)
            let request = UNNotificationRequest(identifier: prefix + reminder.id, content: content,
                                                trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false))
            try? await center.add(request)
        }
    }
}
