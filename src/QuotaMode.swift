import Foundation

enum QuotaMode: String {
  case used, remaining
  static let key = "quotaDisplayMode"
  static func read(_ defaults: UserDefaults = .standard) -> QuotaMode {
    QuotaMode(rawValue: defaults.string(forKey: key) ?? "") ?? .remaining
  }
  func save(_ defaults: UserDefaults = .standard) { defaults.set(rawValue, forKey: Self.key) }
  var opposite: Self { self == .used ? .remaining : .used }
  var title: String { self == .used ? "已用" : "剩余" }
  var actionTitle: String { "切换为显示" + opposite.title + "额度" }

  func value(used: Double) -> Double {
    let bounded = min(100, max(0, used))
    return self == .used ? bounded : 100 - bounded
  }
  func text(used: Double) -> String {
    let exact = value(used: used)
    // Round once in tenths so the two labels always complement each other.
    let spent = Int((QuotaMode.used.value(used: used) * 10).rounded())
    let number = self == .used ? spent : 1000 - spent
    if number == 0 && exact > 0 { return "<0.1%" }
    if number == 1000 && exact < 100 { return ">99.9%" }
    if number % 10 == 0 { return "\(number/10)%" }
    return "\(number/10).\(number%10)%"
  }
}
