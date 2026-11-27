import Foundation

/// The predefined categories (Part 9) and system accounts created on first launch.
///
/// IDs are fixed so that two devices that both seed defaults before their first
/// iCloud sync create the same records instead of duplicates.
public enum DefaultChart {
    public static let openingBalanceEquityID = UUID(uuidString: "00000000-0000-4000-8000-00000000E001")!
    public static let interestIncomeID = UUID(uuidString: "00000000-0000-4000-8000-00000000A101")!
    public static let interestExpenseID = UUID(uuidString: "00000000-0000-4000-8000-00000000B101")!
    public static let bankFeesID = UUID(uuidString: "00000000-0000-4000-8000-00000000B102")!

    /// Localisation keys double as stable names; the UI translates system names
    /// but never translates names the user typed (Part 25).
    public static let incomeCategories = ["Salary", "Business Income", "Rental Income", "Investment Income", "Other Income"]
    public static let expenseCategories = ["Groceries", "Fuel", "Electricity", "Gas", "Water", "Shopping", "Education",
                                           "Medical", "Entertainment", "Transportation", "Household", "Internet",
                                           "Mobile", "Restaurants", "Travel", "Personal", "Other Expenses"]

    public static func accounts() -> [LedgerAccount] {
        var result: [LedgerAccount] = [
            LedgerAccount(id: openingBalanceEquityID, name: "Opening Balance", kind: .openingBalanceEquity, isSystem: true),
            LedgerAccount(id: interestIncomeID, name: "Interest Received", kind: .incomeCategory, isSystem: true),
            LedgerAccount(id: interestExpenseID, name: "Interest Paid", kind: .expenseCategory, isSystem: true),
            LedgerAccount(id: bankFeesID, name: "Bank Charges & Fees", kind: .expenseCategory, isSystem: true),
        ]
        for (i, name) in incomeCategories.enumerated() {
            result.append(LedgerAccount(id: stableID(prefix: "A0", index: i), name: name, kind: .incomeCategory, isSystem: true))
        }
        for (i, name) in expenseCategories.enumerated() {
            result.append(LedgerAccount(id: stableID(prefix: "B0", index: i), name: name, kind: .expenseCategory, isSystem: true))
        }
        return result
    }

    static func stableID(prefix: String, index: Int) -> UUID {
        let two = index < 10 ? "0\(index)" : "\(index)"
        return UUID(uuidString: "00000000-0000-4000-8000-00000000\(prefix)\(two)")!
    }
}
