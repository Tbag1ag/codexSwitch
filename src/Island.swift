import AppKit
import QuartzCore

private final class CountdownPanel: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

private final class IslandUndo: NSButton {
  private var hover: NSTrackingArea?
  private var inside = false
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override var isHighlighted: Bool { didSet { needsDisplay = true } }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let hover { removeTrackingArea(hover) }
    let area = NSTrackingArea(
      rect: bounds, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
      owner: self, userInfo: nil)
    addTrackingArea(area)
    hover = area
  }

  override func mouseEntered(with event: NSEvent) {
    inside = true
    needsDisplay = true
  }
  override func mouseExited(with event: NSEvent) {
    inside = false
    needsDisplay = true
  }
  override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

  override func draw(_ dirtyRect: NSRect) {
    let fill = isHighlighted ? 0.68 : (inside ? 1.0 : 0.91)
    NSColor(white: fill, alpha: 1).setFill()
    NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
    let attrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: NSColor.black,
    ]
    let label = title as NSString
    let size = label.size(withAttributes: attrs)
    label.draw(
      at: NSPoint(x: round(bounds.midX - size.width / 2), y: round(bounds.midY - size.height / 2)),
      withAttributes: attrs)
  }
}

private final class IslandClock: NSView {
  var fraction: Double = 1 { didSet { needsDisplay = true } }
  var second: Int = 5 {
    didSet {
      guard second != oldValue else { return }
      setAccessibilityLabel("剩余 \(second) 秒")
      needsDisplay = true
    }
  }

  override func draw(_ dirtyRect: NSRect) {
    let circle = bounds.insetBy(dx: 2, dy: 2)
    let stroke = NSBezierPath(ovalIn: circle)
    stroke.lineWidth = 2.8
    NSColor(white: 1, alpha: 0.19).setStroke()
    stroke.stroke()
    NSColor(srgbRed: 0.41, green: 0.96, blue: 0.79, alpha: 1).setStroke()
    if fraction >= 1 {
      stroke.stroke()
    } else if fraction > 0 {
      let arc = NSBezierPath()
      arc.lineWidth = stroke.lineWidth
      arc.lineCapStyle = .round
      arc.appendArc(
        withCenter: NSPoint(x: bounds.midX, y: bounds.midY), radius: circle.width / 2,
        startAngle: 90, endAngle: 90 - fraction * 360, clockwise: true)
      arc.stroke()
    }
    let attrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedDigitSystemFont(ofSize: 20, weight: .semibold),
      .foregroundColor: NSColor.white,
    ]
    let digit = String(second) as NSString
    let size = digit.size(withAttributes: attrs)
    digit.draw(
      at: NSPoint(x: round(bounds.midX - size.width / 2), y: round(bounds.midY - size.height / 2)),
      withAttributes: attrs)
  }
}

/// Rendering and expiry use the same monotonic start time.
final class SwitchIsland {
  private let panel = CountdownPanel(
    contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
    backing: .buffered, defer: false)
  private let face = NSView()
  private let clock = IslandClock()
  private let heading = NSTextField(labelWithString: "即将退出并切换账号")
  private let account = NSTextField(labelWithString: "")
  private let undo = IslandUndo()
  private var cancelAction: (() -> Void)?
  private var ticker: Timer?
  private var screenID: NSNumber?
  private var started = 0.0

  init() {
    panel.isReleasedWhenClosed = false
    panel.isFloatingPanel = true
    panel.hidesOnDeactivate = false
    panel.isMovable = false
    panel.isOpaque = false
    panel.hasShadow = true
    panel.backgroundColor = .clear
    panel.level = .statusBar
    panel.collectionBehavior = [
      .canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary,
    ]
    panel.animationBehavior = .none
    panel.title = "切换账号倒计时"
    panel.contentView = face
    face.wantsLayer = true
    face.layer?.backgroundColor =
      NSColor(srgbRed: 0.025, green: 0.027, blue: 0.03, alpha: 1).cgColor
    face.layer?.cornerRadius = 36
    face.layer?.borderWidth = 0.75
    face.layer?.borderColor = NSColor(white: 1, alpha: 0.15).cgColor
    clock.setAccessibilityElement(true)
    clock.setAccessibilityRole(.staticText)
    clock.setAccessibilityLabel("剩余 5 秒")
    heading.font = .systemFont(ofSize: 15, weight: .semibold)
    heading.textColor = .white
    account.font = .systemFont(ofSize: 12.5, weight: .regular)
    account.textColor = NSColor(white: 0.76, alpha: 1)
    account.lineBreakMode = .byTruncatingMiddle
    account.maximumNumberOfLines = 1
    undo.isBordered = false
    undo.title = "撤销"
    undo.setAccessibilityLabel("撤销")
    undo.setButtonType(.momentaryChange)
    undo.target = self
    undo.action = #selector(cancel)
    for view in [clock, heading, account, undo] as [NSView] { face.addSubview(view) }
    NotificationCenter.default.addObserver(
      self, selector: #selector(displayChanged),
      name: NSApplication.didChangeScreenParametersNotification, object: nil)
  }

  private func id(_ screen: NSScreen) -> NSNumber? {
    screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
  }

  private func position(_ screen: NSScreen) {
    screenID = id(screen)
    let frame = screen.frame
    let width = min(366, frame.width - 16)
    let top = min(screen.visibleFrame.maxY, frame.maxY - screen.safeAreaInsets.top)
    panel.setFrame(
      NSRect(x: round(frame.midX - width / 2), y: floor(top - 80), width: width, height: 72),
      display: true)
    clock.frame = NSRect(x: 16, y: 14, width: 44, height: 44)
    heading.frame = NSRect(x: 73, y: 37, width: width - 174, height: 21)
    account.frame = NSRect(x: 73, y: 16, width: width - 174, height: 18)
    undo.frame = NSRect(x: width - 89, y: 17, width: 74, height: 38)
    panel.invalidateShadow()
  }

  @objc private func displayChanged() {
    guard panel.isVisible else { return }
    if let screen = NSScreen.screens.first(where: { id($0) == screenID }) ?? NSScreen.main
      ?? NSScreen.screens.first
    {
      position(screen)
    }
  }

  func show(target: String, onCancel: @escaping () -> Void, onElapsed: @escaping () -> Void) {
    hide()
    guard
      let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
        ?? NSScreen.main ?? NSScreen.screens.first
    else {
      onCancel()
      return
    }
    cancelAction = onCancel
    account.stringValue = target
    clock.second = 5
    clock.fraction = 1
    position(screen)
    let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    if !reduce {
      let pop = CASpringAnimation(keyPath: "transform.scale")
      pop.fromValue = 0.94
      pop.toValue = 1
      pop.stiffness = 420
      pop.damping = 33
      pop.duration = 0.38
      face.layer?.add(pop, forKey: "island.open")
    }
    panel.orderFrontRegardless()
    started = ProcessInfo.processInfo.systemUptime
    let timer = Timer(timeInterval: reduce ? 0.1 : 1 / 30.0, repeats: true) { [weak self] timer in
      guard let self, self.ticker === timer else {
        timer.invalidate()
        return
      }
      let left = max(0, 5 - (ProcessInfo.processInfo.systemUptime - self.started))
      self.clock.second = max(1, Int(ceil(left)))
      self.clock.fraction = (reduce ? ceil(left) : left) / 5
      if left == 0 {
        timer.invalidate()
        onElapsed()
      }
    }
    ticker = timer
    RunLoop.main.add(timer, forMode: .common)
  }

  @objc private func cancel() {
    let action = cancelAction
    hide()
    action?()
  }

  func hide() {
    ticker?.invalidate()
    ticker = nil
    cancelAction = nil
    face.layer?.removeAnimation(forKey: "island.open")
    panel.orderOut(nil)
  }

  deinit {
    ticker?.invalidate()
    NotificationCenter.default.removeObserver(self)
  }
}
