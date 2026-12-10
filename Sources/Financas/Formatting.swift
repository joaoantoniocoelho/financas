import Foundation
import SwiftUI

private struct HideAmountsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var hideAmounts: Bool {
        get { self[HideAmountsKey.self] }
        set { self[HideAmountsKey.self] = newValue }
    }
}

struct NextSalary {
    var date: Date
    var amount: Double
    var description: String
    var days: Int
}

enum AppFormat {
    static let currency: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.locale = Locale(identifier: "pt_BR")
        return f
    }()

    static func money(_ value: Double, hidden: Bool = false) -> String {
        if hidden { return "R$ ••••" }
        return currency.string(from: NSNumber(value: value)) ?? "R$ 0,00"
    }

    private static let foreignFormatters: [ForeignCurrency: NumberFormatter] = Dictionary(uniqueKeysWithValues: ForeignCurrency.allCases.map { code in
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.locale = Locale(identifier: "pt_BR")
        f.currencyCode = code.rawValue
        f.currencySymbol = code.symbol
        return (code, f)
    })

    /// A balance in its own currency, or in reais when `currency` is nil.
    static func money(_ value: Double, in currency: ForeignCurrency?, hidden: Bool = false) -> String {
        guard let currency, let formatter = foreignFormatters[currency] else { return money(value, hidden: hidden) }
        if hidden { return "\(currency.symbol) ••••" }
        return formatter.string(from: NSNumber(value: value)) ?? "\(currency.symbol) 0,00"
    }

    static let date: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "pt_BR")
        f.dateStyle = .short
        return f
    }()
}
