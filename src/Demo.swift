#if UI_TEST
  import SwiftUI
  import AppKit
  extension MenuController {
    func shot(_ view: NSView, _ name: String) {
      view.layoutSubtreeIfNeeded()
      guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
      view.cacheDisplay(in: view.bounds, to: rep)
      guard let directory = ProcessInfo.processInfo.environment["DEMO_OUTPUT"] else { return }
      let file = URL(fileURLWithPath: directory, isDirectory: true).appendingPathComponent(
        name + ".png")
      try! rep.representation(using: .png, properties: [:])!.write(to: file)
    }
    func demo() {
      accounts = [
        Account(id: "test1", label: "mo•••ng@example.com", active: true),
        Account(id: "test2", label: "te•••st@example.com", active: false),
      ]
      usage = Usage(
        id: "test1", plan: "Pro Lite", updatedAt: Date().timeIntervalSince1970,
        windows: [Limit(used: 17, minutes: 10080, reset: Date().timeIntervalSince1970 + 501000)])
      if quotaMode != .used { toggleQuotaMode() }
      let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 350, height: 370), styleMask: [.borderless],
        backing: .buffered, defer: false)
      w.contentView = host.view
      w.appearance = NSAppearance(named: .aqua)
      w.setContentSize(host.view.fittingSize)
      w.setFrameOrigin(NSPoint(x: -3000, y: -3000))
      w.orderFront(nil)
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
        w.setContentSize(self.host.view.fittingSize)
        if CommandLine.arguments.contains("--settings") {
          self.shot(self.host.view, "settings-preview")
          exit(0)
        }
        self.shot(self.host.view, "home-test")
        if CommandLine.arguments.contains("--quota") {
          precondition(self.item.button?.title == " 17%")
          self.toggleQuotaMode()
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            self.shot(self.host.view, "home-left")
            precondition(
              self.item.button?.title == " 83%"
                && self.item.button?.toolTip?.contains("本周剩余 83%") == true)
            self.toggleQuotaMode()
            precondition(
              self.item.button?.title == " 17%" && self.usage?.windows.first?.used == 17
                && self.pending == nil)
            print("PASS 17% → 83% → 17%")
            exit(0)
          }
          return
        }
        w.orderOut(nil)
        if CommandLine.arguments.contains("--panel") { exit(0) }
        self.schedule(self.others[0])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.52) {
          let panel = NSApp.windows.first { $0.title == "切换账号倒计时" }!
          self.shot(panel.contentView!, "island-test")
          let btn = panel.contentView!.subviews.compactMap { $0 as? NSButton }.first!
          btn.performClick(nil)
          precondition(self.pending == nil && !self.busy)
          let start = ProcessInfo.processInfo.systemUptime
          self.schedule(self.others[0])
          for i in 0..<5 {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) + 0.45) {
              let label =
                panel.contentView!.subviews.compactMap { $0.accessibilityLabel() }.first {
                  $0.contains("剩余")
                } ?? ""
              print(label)
              precondition(label == "剩余 \(5-i) 秒" && self.pending != nil)
            }
          }
          DispatchQueue.main.asyncAfter(deadline: .now() + 5.5) {
            precondition(self.pending == nil && !panel.isVisible)
            let actual = self.commitTime! - start
            print("实测触发秒数", actual)
            fflush(stdout)
            precondition(actual >= 5 && actual < 5.5)
            print("PASS")
            exit(0)
          }
        }
      }
    }
  }
#endif
