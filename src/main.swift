import AppKit
import ApplicationServices
import ServiceManagement
import SwiftUI

struct Account: Decodable {
  let id: String
  let label: String
  let active: Bool
}
let resources = Bundle.main.resourceURL!

final class MenuController: NSObject, NSApplicationDelegate, ObservableObject {
  let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  let pop = NSPopover()
  let island = SwitchIsland()
  @Published var accounts: [Account] = []
  @Published var usage: Usage? { didSet { status() } }
  @Published private(set) var quotaMode = QuotaMode.read() { didSet { status() } }
  @Published var fetching = false
  @Published var listing = false
  @Published var busy = false
  @Published var busyText = ""
  @Published var switchError: String?
  @Published var usageError: String?
  @Published var login = false
  @Published private(set) var syncSections = UserDefaults.standard.bool(forKey:"syncSections")
  func setSync(_ on: Bool) {
    guard !busy else { return }
    syncSections=on
    UserDefaults.standard.set(on, forKey:"syncSections")
    if on && !AXIsProcessTrusted() { requestAccess() }
  }
  private func requestAccess() {
    pop.performClose(nil)
    let key=kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
    _=AXIsProcessTrustedWithOptions([key:true] as CFDictionary)
    if let pane=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
      NSWorkspace.shared.open(pane)
    }
  }
  @Published var loginApproval = false
  @Published var loginError: String?
  var active: Account? { accounts.first(where: { $0.active }) }
  var others: [Account] { accounts.filter { !$0.active } }
  var revision = 0
  var pending: Pipe?
  #if UI_TEST
    var commitTime: TimeInterval?
  #endif
  var token = UUID()
  var refreshClock: Timer?
  var escape: Any?
  var lastRead = Date.distantPast
  var host: NSHostingController<HomePanel>!
  private let emblem = NSImage(
    systemSymbolName: "arrow.left.arrow.right.circle", accessibilityDescription: "codexSwitch")

  func applicationDidFinishLaunching(_ n: Notification) {
    if let id = Bundle.main.bundleIdentifier,
      NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1
    {
      NSApp.terminate(nil)
      return
    }
    NSApp.setActivationPolicy(.accessory)
    signal(SIGPIPE, SIG_IGN)
    item.button?.target = self
    item.button?.action = #selector(toggle)
    item.button?.imagePosition = .imageLeading
    pop.behavior = .transient
    host = NSHostingController(rootView: HomePanel(model: self))
    host.sizingOptions = [.preferredContentSize]
    pop.contentViewController = host
    syncLogin()
    status()
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(sleeping), name: NSWorkspace.willSleepNotification, object: nil)
    #if UI_TEST
      demo()
    #else
      refresh(force: true)
      // Opening the app from Finder or the Dock should reveal its menu.
      // Login items start quietly in the menu bar.
      let event = NSAppleEventManager.shared().currentAppleEvent
      let launchKind = event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
      if launchKind != OSType(keyAELaunchedAsLogInItem)
        && event?.paramDescriptor(forKeyword: AEKeyword(keyAELaunchedAsLogInItem)) == nil
      {
        DispatchQueue.main.async { [weak self] in self?.showFromDock() }
      }
      refreshClock = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
        guard let self = self else { return }
        self.refresh(force: false)
      }
    #endif
  }
  private func showFromDock() {
    guard pending == nil, host != nil else { return }
    NSApp.activate()
    if pop.isShown {
      pop.contentViewController?.view.window?.makeKeyAndOrderFront(nil)
    } else {
      toggle()
    }
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    showFromDock()
    return false
  }
  @objc func sleeping() { if pending != nil { cancel() } }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if pending != nil { cancel() }
    return busy ? .terminateCancel : .terminateNow
  }
  func status() {
    guard let button = item.button else { return }
    let window = usage?.windows.max(by: { $0.used < $1.used })
    let amount = window.map { quotaMode.text(used: $0.used) } ?? (fetching ? "…" : "—")
    let hint =
      window.map { "codexSwitch · \($0.title)\(quotaMode.title) \(amount)" }
      ?? (usageError ?? "codexSwitch · 正在确认用量")
    button.image = emblem
    button.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)
    button.title = " " + amount
    button.toolTip = busy ? busyText : hint
    button.setAccessibilityLabel(pending == nil ? hint + "，查看用量与切换账号" : "点按撤销切换")
  }
  func toggleQuotaMode() {
    guard usage != nil && !busy else { return }
    quotaMode = quotaMode.opposite
    #if !UI_TEST
      quotaMode.save()
    #endif
  }
  @objc func toggle() {
    if pending != nil {
      cancel()
      return
    }
    guard let button = item.button else { return }
    if pop.isShown {
      pop.performClose(nil)
      return
    }
    syncLogin()
    refresh(force: false)
    pop.contentSize = host.view.fittingSize
    pop.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    pop.contentViewController?.view.window?.makeKey()
  }
  func syncLogin() {
    let value = SMAppService.mainApp.status
    login = value == .enabled || value == .requiresApproval
    loginApproval = value == .requiresApproval
  }
  func setLogin(_ on: Bool) {
    loginError = nil
    do {
      if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    } catch { loginError = "未能更改登录项，请检查系统设置。" }
    syncLogin()
  }
  func loginPane() { SMAppService.openSystemSettingsLoginItems() }
  func run(
    _ script: String, _ args: [String], input: Pipe? = nil,
    completion: @escaping (Int32, Data) -> Void
  ) {
    let task = Process()
    let stream = Pipe()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
    task.arguments = [resources.appendingPathComponent(script).path] + args
    task.environment = [
      "PATH": "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin",
      "HOME": FileManager.default.homeDirectoryForCurrentUser.path, "LANG": "en_US.UTF-8",
    ]
    task.standardInput = input ?? FileHandle.nullDevice
    task.standardOutput = stream
    task.standardError = stream
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        try task.run()
        let bytes = stream.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        DispatchQueue.main.async { completion(task.terminationStatus, bytes) }
      } catch { DispatchQueue.main.async { completion(2, Data("无法运行本机组件".utf8)) } }
    }
  }
  func refresh(force: Bool) {
    guard !busy, !listing else { return }
    guard FileManager.default.isExecutableFile(atPath: "/usr/bin/ruby") else {
      revision += 1
      fetching = false
      accounts = []
      usage = nil
      usageError = "系统 Ruby 不可用，请检查 macOS 运行环境。"
      return
    }
    listing = true
    let rev = revision
    run("engine.rb", ["list"]) { [weak self] code, data in
      guard let self = self, self.revision == rev else { return }
      self.listing = false
      guard code == 0, let found = try? JSONDecoder().decode([Account].self, from: data),
        found.filter({ $0.active }).count == 1, let a = found.first(where: { $0.active })
      else {
        self.accounts = []
        self.usageError = "请安装 CodexBar，在设置里选择 Providers → Codex → Add Account 完成登录，再点「重新获取」。"
        self.usage = nil
        self.revision += 1
        self.fetching = false
        return
      }
      let changed = self.active?.id != a.id
      self.accounts = found
      if changed {
        self.usage = nil
        self.usageError = nil
        self.revision += 1
        self.fetching = false
      }
      if self.usage.map({
        Date().timeIntervalSince1970 - $0.updatedAt > 900
          || $0.windows.contains(where: { ($0.reset ?? .infinity) <= Date().timeIntervalSince1970 })
      }) == true {
        self.usage = nil
      }
      if !self.fetching
        && (force || changed || self.usage == nil || Date().timeIntervalSince(self.lastRead) > 45)
      {
        self.getUsage(a.id)
      }
    }
  }
  func getUsage(_ id: String) {
    fetching = true
    let rev = revision
    run("usage.rb", []) { [weak self] code, data in
      guard let self = self, self.revision == rev, self.active?.id == id else { return }
      self.fetching = false
      guard code == 0, let u = try? JSONDecoder().decode(Usage.self, from: data), u.id == id,
        !u.windows.isEmpty
      else {
        self.usage = nil
        self.usageError = "无法确认当前用量，请刷新"
        return
      }
      self.lastRead = Date()
      self.usageError = nil
      self.usage = u
    }
  }
  func clearCountdown() {
    if let escape {
      NSEvent.removeMonitor(escape)
      self.escape = nil
    }
    island.hide()
  }
  func cancel() {
    guard let pipe = pending else { return }
    token = UUID()
    pending = nil
    clearCountdown()
    try? pipe.fileHandleForWriting.close()
    busy = false
    busyText = ""
    switchError = nil
    status()
    #if UI_TEST
      print("CANCELLED")
      fflush(stdout)
    #endif
  }
  func schedule(_ to: Account) {
    guard !busy, !listing, let from = active, others.contains(where: { $0.id == to.id }) else {
      return
    }
    #if !UI_TEST
      if syncSections && !AXIsProcessTrusted() {
        switchError="请允许辅助功能，或关闭分区同步。尚未切号。"
        requestAccess()
        return
      }
    #endif
    let pipe = Pipe()
    let request = UUID()
    token = request
    busy = true
    busyText = "即将退出 Codex 并切换账号，点按可撤销"
    switchError = nil
    pending = pipe
    pop.performClose(nil)
    status()
    let deadline: () -> Void = { [weak self] in
      guard let self = self, self.token == request, let p = self.pending else { return }
      self.pending = nil
      self.clearCountdown()
      self.busyText = "正在切换账号…"
      DispatchQueue.main.asyncAfter(deadline: .now() + 50) { [weak self] in
        guard let self = self, self.token == request, self.busy else { return }
        self.busyText = "正在核对切换结果，请稍候"
        self.status()
      }
      self.revision += 1
      self.fetching = false
      self.listing = false
      self.usage = nil
      self.status()
      try? p.fileHandleForWriting.write(contentsOf: Data("SWITCH\n".utf8))
      try? p.fileHandleForWriting.close()
      #if UI_TEST
        self.commitTime = ProcessInfo.processInfo.systemUptime
        print("COMMITTED")
        fflush(stdout)
      #endif
    }
    escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      if event.keyCode == 53 {
        self?.cancel()
        return nil
      }
      return event
    }
    island.show(target: to.label, onCancel: { [weak self] in self?.cancel() }, onElapsed: deadline)
    guard pending != nil else { return }
    #if !UI_TEST
      run("engine.rb", ["switch", from.id, to.id, syncSections ? "--keep-sections" : "--no-sections"], input: pipe) {
        [weak self] code, bytes in
        guard let self = self, self.token == request else { return }
        if self.pending != nil { self.cancel() }
        self.finish(code, bytes)
      }
    #endif
  }
  func finish(_ code: Int32, _ data: Data) {
    busy = false
    busyText = ""
    status()
    refresh(force: true)
    guard code != 0 else { return }
    let result = String(decoding: data, as: UTF8.self).trimmingCharacters(
      in: .whitespacesAndNewlines)
    if code == 5 {
      switchError = "切换超时，已停止。"
    } else if code == 2 && !result.isEmpty && result.count <= 100
      && !result.contains(where: { "\n/@".contains($0) })
    {
      switchError = result
    } else {
      switchError = "无法确认切换结果，请在 CodexBar 中核对当前账号。"
    }
    if !pop.isShown { toggle() }
  }
}
let app = NSApplication.shared
let controller = MenuController()
app.delegate = controller
app.run()
