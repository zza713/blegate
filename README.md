# 道闸遥控 · iOS 版源码工程

Swift + SwiftUI + CoreBluetooth 重写的 BLE 道闸遥控 App，功能与安卓版 v4 对齐。
完整说明见 `docs/BLE道闸遥控-iOS版说明.md`。

## 快速上手

```bash
# 打开工程（Xcode 14+）
open GateRemote.xcodeproj

# 工程打不开时的兜底：用 XcodeGen 重新生成
brew install xcodegen && xcodegen generate

# 未签名构建（不需要开发者账号）
xcodebuild -project GateRemote.xcodeproj -scheme GateRemote \
  -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
```

## 使用新版

1. 站在自己的道闸旁，在「首页 → 添加道闸」选择设备。连接后自动枚举可写特征并逐条试写候选指令；闸机一动就确认命中，再命名保存。每台闸保存独立副本。
2. 试写候选由用户在「更多 → 调试」中维护；知道厂家指令时，也可从向导进入「指令编辑」手动填写。设备支持写入并不能证明指令有效。
3. 首页选择道闸并再次确认。显示「已发送」后请看闸杆，未确认结果前请勿连续操作。长按卡片管理默认闸、名称和配对。
4. 首页齿轮和「AI → 设置」都能管理中转站。只向信任的 HTTPS 地址提交密钥。测试读取模型列表，聊天使用 Responses 流式接口。切换预设时清空对话。

本次改版仅在 Windows 上做静态检查，编译和运行仍需在 macOS 与真实设备上验证。
