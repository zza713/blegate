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

## 两个必须自己填的地方

1. **BLE 占位参数**：控制页 →「指令编辑」，把服务 UUID / 特征 UUID / 写入方式 / 指令字节改成自家道闸的真实值（默认占位值在 `GateRemote/Models/CommandSpec.swift`）。
2. **AI Key**：顶栏「AI」→「设置」→ 填接口地址 / 模型名 / API Key（Key 存 Keychain，源码里没有任何密钥）。

## 重要提醒

本工程在无 Swift 工具链的沙箱里手写，只做过结构自检（工程引用完整、括号平衡），**未经 `xcodebuild` 真编译**；首次编译若报语法小错，按提示修正即可。
