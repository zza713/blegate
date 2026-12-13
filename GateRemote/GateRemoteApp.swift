import SwiftUI

@main
struct GateRemoteApp: App {
    /// 全局唯一的调度中心（扫描 / 连接 / 写指令 / 自动开闸）。
    @StateObject private var model = GateModel()

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .onAppear { model.startup() }
        }
    }
}
