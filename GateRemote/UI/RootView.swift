import SwiftUI

/// 底部 5 个 Tab：控制 / 识别 / 调试 / 智能 / 日志。
/// 「AI 调试助手」放在顶栏右侧的 AI 按钮里，不进底 Tab（正好 5 项，不会被系统折叠）。
struct RootView: View {
    @ObservedObject var model: GateModel
    @StateObject private var ai = AiChatModel()

    @State private var selection: Tab = .control
    @State private var showAI = false

    enum Tab: Hashable {
        case control, signal, debug, smart, log
    }

    var body: some View {
        TabView(selection: $selection) {
            tab(tabTitle: "控制", navTitle: "控制台", systemImage: "dot.radiowaves.left.and.right", tag: .control) {
                ConsoleView(model: model)
            }
            tab(tabTitle: "识别", navTitle: "识别", systemImage: "scope", tag: .signal) {
                SignalView(model: model)
            }
            tab(tabTitle: "调试", navTitle: "调试", systemImage: "wrench.and.screwdriver", tag: .debug) {
                DebugView(model: model)
            }
            tab(tabTitle: "智能", navTitle: "智能", systemImage: "wand.and.stars", tag: .smart) {
                SmartView(model: model)
            }
            tab(tabTitle: "日志", navTitle: "日志", systemImage: "list.bullet.rectangle", tag: .log) {
                LogView(model: model)
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                ToastBanner(text: toast)
            }
        }
        .sheet(isPresented: $showAI) {
            AiChatView(model: model, chat: ai)
        }
        .onAppear { ai.attach(model: model) }
    }

    @ViewBuilder
    private func tab<Content: View>(tabTitle: String,
                                    navTitle: String,
                                    systemImage: String,
                                    tag: Tab,
                                    @ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            content()
                .navigationTitle(navTitle)
                .navigationBarTitleDisplayMode(.inline)
                .gateToolbar(model: model, showAI: $showAI)
        }
        .tabItem {
            Label(tabTitle, systemImage: systemImage)
        }
        .tag(tag)
    }
}
