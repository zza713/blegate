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

## 不知道自家道闸的 UUID / 指令字节？

控制页（或调试页）有一个 **「一键试写：自动找开闸指令」** 按钮：连上道闸后点一下，它会自动挑出可写特征、挨个试常见候选字节（默认 `01 00` / `02 00` / `03 00` / `04 01` / `01` / `00` / `A0 01` / `55 AA`，可在向导里编辑）。你只要在闸机动的时候点「闸机开了！就这条」，它立刻停下并记住这条，还能一键写进控制页的「打开道闸」。详见 `docs/BLE道闸遥控-iOS版说明.md` 第 6 节。

## 两个必须自己填的地方

1. **BLE 占位参数**：控制页 →「指令编辑」，把服务 UUID / 特征 UUID / 写入方式 / 指令字节改成自家道闸的真实值（默认占位值在 `GateRemote/Models/CommandSpec.swift`）。不想手填就先跑「一键试写」。
2. **AI Key**：顶栏「AI」→「设置」→ 填接口地址 / 模型名 / API Key（Key 存 Keychain，源码里没有任何密钥）。

## 重要提醒

本工程最初在无 Swift 工具链的沙箱里手写（只做过结构自检），现在已在 **GitHub Actions 的 `macos-latest` 上 `xcodebuild` 编译通过**：每次 push 自动出**未签名 IPA**（上传为 artifact `blegate-unsigned-ipa`），可直接给 TrollStore 安装。
