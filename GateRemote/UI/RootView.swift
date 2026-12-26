import SwiftUI

enum GateTool: Hashable { case signal, debug, smart, log, console, commands }

struct RootView: View {
    @ObservedObject var model: GateModel
    @StateObject private var ai = AiChatModel()
    @State private var selection: Tab = .home
    @State private var path: [GateTool] = []

    enum Tab: Hashable { case home, ai, more }

    var body: some View {
        TabView(selection: $selection) {
            NavigationStack {
                HomeView(model: model, chat: ai) { destination in
                    selection = .more
                    path = [destination]
                }
            }
                .tabItem { Label("首页", systemImage: "house.fill") }.tag(Tab.home)
            AiChatView(model: model, chat: ai)
                .tabItem { Label("AI", systemImage: "sparkles") }.tag(Tab.ai)
            NavigationStack(path: $path) { MoreView(model: model) }
                .tabItem { Label("更多", systemImage: "ellipsis.circle") }.tag(Tab.more)
        }
        .overlay(alignment: .bottom) { if let toast = model.toast { ToastBanner(text: toast).allowsHitTesting(false).padding(.bottom, selection == .home ? 100 : 0) } }
        .onAppear { ai.attach(model) }
        .onChange(of: selection) { tab in if tab != .home { model.cancelOpening() } }
    }
}

private struct MoreView: View {
    @ObservedObject var model: GateModel

    var body: some View {
        List {
            Section("设备工具") {
                row("识别", "scope", .signal)
                row("调试", "wrench.and.screwdriver", .debug)
                row("智能", "wand.and.stars", .smart)
                row("日志", "list.bullet.rectangle", .log)
                row("旧控制台", "dot.radiowaves.left.and.right", .console)
                row("指令编辑", "text.badge.plus", .commands)
            }
            Section("连接状态") {
                Text(model.statusText)
            }
            Section("关于") {
                Text("首页只保留常用开闸操作。设备枚举、指令编辑、自动触发和日志在这里继续使用。")
                    .font(.footnote).foregroundColor(.secondary)
            }
        }
        .navigationTitle("更多")
        .navigationDestination(for: GateTool.self) { selected in
            content(selected).navigationTitle(title(selected)).navigationBarTitleDisplayMode(.inline)
        }
    }

    private func row(_ title: String, _ icon: String, _ value: GateTool) -> some View {
        NavigationLink(value: value) { Label(title, systemImage: icon) }
    }

    @ViewBuilder private func content(_ selected: GateTool) -> some View {
        switch selected {
        case .signal: SignalView(model: model)
        case .debug: DebugView(model: model)
        case .smart: SmartView(model: model)
        case .log: LogView(model: model)
        case .console: ConsoleView(model: model)
        case .commands: CommandEditorView(model: model)
        }
    }

    private func title(_ selected: GateTool) -> String {
        switch selected { case .signal: return "识别"; case .debug: return "调试"; case .smart: return "智能"; case .log: return "日志"; case .console: return "控制台"; case .commands: return "指令编辑" }
    }
}
