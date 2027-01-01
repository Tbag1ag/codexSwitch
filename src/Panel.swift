import SwiftUI

struct Usage: Decodable {
  let id: String
  let plan: String
  let updatedAt: Double
  let windows: [Limit]
}
struct Limit: Decodable {
  let used: Double
  let minutes: Int
  let reset: Double?
  var title: String {
    switch minutes {
    case 10080: return "本周"
    case 1440: return "今日"
    case 300: return "5 小时"
    default: return minutes % 60 == 0 ? "\(minutes / 60) 小时额度" : "\(minutes) 分钟额度"
    }
  }
}
func dateString(_ value: Double, _ pattern: String) -> String {
  let f = DateFormatter()
  f.locale = Locale(identifier: "zh_CN")
  f.dateFormat = pattern
  return f.string(from: Date(timeIntervalSince1970: value))
}
struct TouchIcon: View {
  var icon: String
  var title: String
  var action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
        .frame(width: 28, height: 28).background(
          .primary.opacity(hover ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 8)
        )
        .contentShape(Rectangle())
    }.buttonStyle(.plain).onHover { hover = $0 }.help(title).accessibilityLabel(title)
  }
}
struct QuotaView: View {
  let limit: Limit
  let mode: QuotaMode
  @Environment(\.colorScheme) var scheme
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  var tint: Color {
    if limit.used >= 95 { return .red }
    if limit.used >= 80 { return .orange }
    return scheme == .dark
      ? Color(red: 0.39, green: 0.87, blue: 0.77) : Color(red: 0.02, green: 0.50, blue: 0.43)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .lastTextBaseline, spacing: 7) {
        Text(mode.text(used: limit.used)).font(
          .system(size: 37, weight: .semibold, design: .rounded)
        ).monospacedDigit()
        Text(limit.title + mode.title).font(.system(size: 12, weight: .medium)).foregroundStyle(
          .secondary)
        Spacer(minLength: 4)
        Text(mode.opposite.title + " " + mode.opposite.text(used: limit.used)).font(
          .system(size: 12, weight: .semibold)
        ).monospacedDigit()
      }.lineLimit(1).minimumScaleFactor(0.82)
      GeometryReader { g in
        ZStack(alignment: .leading) {
          Capsule().fill(Color.primary.opacity(0.085))
          Capsule().fill(tint)
            .frame(width: g.size.width * mode.value(used: limit.used) / 100)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: mode)
        }
      }.frame(height: 8).accessibilityHidden(true)
      if let reset = limit.reset {
        Label(dateString(reset, "M月d日 HH:mm") + " 重置", systemImage: "clock.arrow.circlepath")
          .font(.system(size: 12)).foregroundStyle(.secondary)
      }
    }
  }
}
struct HomePanel: View {
  @ObservedObject var model: MenuController
  #if UI_TEST
    @State private var settings = CommandLine.arguments.contains("--settings")
  #else
    @State private var settings = false
  #endif
  @Environment(\.colorScheme) var scheme
  var body: some View {
    Group {
      if settings { preferences } else { home }
    }
    .padding(18).frame(width: 350).fixedSize(horizontal: true, vertical: true)
    .background(Color(nsColor: .windowBackgroundColor).opacity(0.64))
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
    { _ in model.syncLogin() }
    .onDisappear { settings = false }
  }
  var home: some View {
    VStack(alignment: .leading, spacing: 15) {
      HStack(spacing: 9) {
        Text("当前用量").font(.system(size: 17, weight: .semibold))
        if let p = model.usage?.plan {
          Text(p).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Color.primary.opacity(0.06), in: Capsule())
        }
        Spacer()
        TouchIcon(icon: "arrow.left.arrow.right", title: model.quotaMode.actionTitle) {
          model.toggleQuotaMode()
        }.disabled(model.busy || model.usage == nil)
        if model.fetching {
          ProgressView().controlSize(.small).frame(width: 28, height: 28)
        } else {
          TouchIcon(icon: "arrow.clockwise", title: "刷新用量") { model.refresh(force: true) }.disabled(
            model.busy)
        }
        TouchIcon(icon: "gearshape", title: "设置") {
          model.syncLogin()
          settings = true
        }
      }
      HStack(spacing: 6) {
        Image(systemName: "person.crop.circle.fill").font(.system(size: 15))
        Text(model.active?.label ?? (model.listing ? "读取当前账号…" : "未确认当前账号"))
          .font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
        Spacer(minLength: 4)
        if let usage = model.usage {
          Text(dateString(usage.updatedAt, "HH:mm") + " 更新").font(.system(size: 11))
            .monospacedDigit()
        }
      }.foregroundStyle(.secondary).padding(.top, -9)
      if let u = model.usage {
        VStack(alignment: .leading, spacing: 15) {
          ForEach(u.windows, id: \.minutes) { w in
            QuotaView(limit: w, mode: model.quotaMode)
          }
        }
      } else {
        VStack(alignment: .leading, spacing: 9) {
          if model.busy {
            Text("切换完成后会自动刷新用量。").foregroundStyle(.secondary)
          } else if model.fetching || model.listing {
            Text("正在读取用量…").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
            ProgressView().progressViewStyle(.linear)
          } else {
            Text(model.usageError ?? "用量暂时不可用").foregroundStyle(.secondary).fixedSize(
              horizontal: false, vertical: true)
            HStack(spacing: 16) {
              Button("重新获取") { model.refresh(force: true) }.buttonStyle(.link).disabled(model.busy)
              if model.active == nil {
                Link("下载 CodexBar ↗", destination: URL(string: "https://github.com/steipete/CodexBar/releases/latest")!)
              }
            }
          }
        }.frame(maxWidth: .infinity, minHeight: 78, alignment: .leading)
      }
      if model.busy || model.active != nil {
        Divider()
      }
      if model.busy {
        HStack {
          ProgressView().controlSize(.small)
          Text(model.busyText)
          Spacer()
        }
      } else if model.active != nil && model.others.isEmpty {
        Text(model.listing ? "正在读取账号…" : "在 CodexBar 添加第二个账号后，即可切换。").foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      } else {
        ForEach(model.others, id: \.id) { account in
          HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
              Text("切换到").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
              Text(account.label).font(.system(size: 13, weight: .medium)).lineLimit(1)
                .truncationMode(.middle)
            }
            Spacer(minLength: 3)
            Button {
              model.schedule(account)
            } label: {
              HStack(spacing: 5) {
                Text("切换")
                Image(systemName: "arrow.right").font(.system(size: 11, weight: .bold))
              }
              .font(.system(size: 13, weight: .semibold))
              .padding(.horizontal, 15).frame(height: 32)
              .foregroundStyle(scheme == .dark ? Color.black : Color.white)
              .background(
                scheme == .dark ? Color.white : Color(red: 0.11, green: 0.16, blue: 0.21),
                in: Capsule()
              )
              .contentShape(Capsule())
            }.buttonStyle(.plain).disabled(model.listing || model.active == nil)
              .help("5 秒后退出并重新打开 Codex，倒计时期间可撤销")
          }
        }
      }
      if let issue = model.switchError {
        Text(issue).foregroundStyle(.orange).font(.caption).fixedSize(
          horizontal: false, vertical: true)
      }
    }
  }
  var preferences: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 5) {
        TouchIcon(icon: "chevron.left", title: "返回") { settings = false }
        Text("设置").font(.system(size: 17, weight: .semibold))
        Spacer()
      }
      HStack {
        Text("登录 Mac 时自动启动")
        Spacer()
        Toggle("登录 Mac 时自动启动", isOn: Binding(get: { model.login }, set: { model.setLogin($0) }))
          .labelsHidden().toggleStyle(.switch).controlSize(.small)
      }
      if model.loginApproval {
        Button("在系统设置中允许登录项") { model.loginPane() }.buttonStyle(.link)
      }
      Divider()
      HStack {
        Text("切号后对话分区保持一致")
        Spacer()
        Toggle("切号后对话分区保持一致", isOn: Binding(get: { model.syncSections }, set: { model.setSync($0) }))
          .labelsHidden().toggleStyle(.switch).controlSize(.small).disabled(model.busy)
          .help("试验功能。需要 agent-desktop 和辅助功能权限，会调整目标账号的侧栏并在本机备份标题。")
      }
      if let issue = model.loginError { Text(issue).font(.caption).foregroundStyle(.orange) }
      Divider()
      HStack {
        Spacer()
        Button {
          NSApp.terminate(nil)
        } label: {
          Text("退出 codexSwitch")
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 14).frame(height: 28)
            .foregroundStyle(scheme == .dark ? Color.black : Color.white)
            .background(
              scheme == .dark ? Color.white : Color(red: 0.11, green: 0.16, blue: 0.21),
              in: Capsule()
            )
            .contentShape(Capsule())
        }.buttonStyle(.plain).disabled(model.busy)
      }
    }
  }
}
