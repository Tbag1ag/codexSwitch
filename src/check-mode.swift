import Foundation

@main
struct CheckMode {
  static func main() {
    let suite = "test.mode." + UUID().uuidString
    let store = UserDefaults(suiteName: suite)!
    defer { store.removePersistentDomain(forName: suite) }
    precondition(QuotaMode.read(store) == .remaining)
    let samples: [(Double, String, String)] = [
      (17, "17%", "83%"), (13, "13%", "87%"), (0, "0%", "100%"), (100, "100%", "0%"),
      (0.01, "<0.1%", ">99.9%"), (99.99, ">99.9%", "<0.1%"), (17.25, "17.3%", "82.7%"),
      (1.2, "1.2%", "98.8%"),
    ]
    for (n, used, left) in samples {
      precondition(QuotaMode.used.text(used: n) == used)
      precondition(QuotaMode.remaining.text(used: n) == left)
      precondition(
        abs(QuotaMode.used.value(used: n) + QuotaMode.remaining.value(used: n) - 100) < 0.00001)
      print("已用 \(used) ↔ 剩余 \(left)")
    }
    for mode in [QuotaMode.used, .remaining] {
      mode.save(store)
      precondition(QuotaMode.read(UserDefaults(suiteName: suite)!) == mode)
      precondition(mode.opposite.opposite == mode)
      precondition(mode.actionTitle.contains(mode.opposite.title))
    }
    print("PASS 使用独立测试偏好验证往返和重启记忆")
  }
}
