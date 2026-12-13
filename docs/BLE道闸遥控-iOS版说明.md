# 道闸遥控 · iOS 版说明

本文对应交付物 **`blegate-ios-src.zip`**（Swift + SwiftUI + CoreBluetooth 源码工程），功能与已交付的安卓版 v4 对齐，重写为原生 iOS 实现。

> 先说实话：这份代码是在**没有 Swift 工具链的沙箱里手写**的，只做到了结构自检（工程文件引用完整、每个 Swift 文件的括号 / 字符串 / 注释平衡、无占位残留），**没有经过 `xcodebuild` 真编译**。第一次编译出现语法级小错是可能的，照提示改一下即可；编译 / 打包这类机械活按约定丢给你本地电脑的 dsh 跑，省 Today 额度。

---

## 1. 工程结构与页面结构

```
blegate-ios/
├── GateRemote.xcodeproj/          # 手写的 Xcode 工程（objectVersion 56，Xcode 14+ 可开）
│   └── xcshareddata/xcschemes/GateRemote.xcscheme   # 共享 scheme，xcodebuild -scheme GateRemote 直接用
├── project.yml                    # XcodeGen 兜底方案（工程打不开时用）
├── GateRemote/
│   ├── GateRemoteApp.swift        # @main 入口，注入唯一 GateModel
│   ├── Info.plist                 # 含蓝牙权限说明文案、仅竖屏
│   ├── Core/
│   │   ├── Hex.swift              # 十六进制 ↔ Data（与安卓 Hex.kt 行为一致）
│   │   ├── RssiTracker.swift      # RSSI 中位数平滑 + 趋势（↑ ↓ →）
│   │   ├── SignalIdentifier.swift # 识别打分规则（与 v4 对齐）
│   │   ├── SimulationSource.swift # 识别页「模拟测试」的样本档案 + 3 组样本
│   │   └── Keychain.swift         # 只用来存 AI key（service: com.dazha.blegate）
│   ├── Models/
│   │   ├── BleDevice.swift        # 扫描到的设备 + BroadcastFeatures
│   │   ├── TargetProfile.swift    # 白名单档案（Codable）
│   │   ├── CommandSpec.swift      # ★ BLE 占位参数在这里
│   │   └── Configs.swift          # IdentifyConfig(80/50/-90)、SmartConfig(-65/3/60)
│   ├── BLE/
│   │   ├── GateModel.swift        # 调度中心：扫描→识别→连接→发现服务→写指令→重连→自动开闸→日志
│   │   └── GattRow.swift          # 一条 GATT 特征的展示与能力摘要
│   ├── Store/
│   │   ├── LogBus.swift           # 内存最近 500 条 + 按天落盘 Documents/logs/
│   │   └── PrefsStore.swift       # UserDefaults(JSON)：备注/白名单/指令表/阈值
│   ├── AI/
│   │   ├── AiModels.swift         # AiRole / AiMessage / AiConfig
│   │   ├── AiClient.swift         # POST {baseUrl}/responses，SSE 流式
│   │   ├── AiContextBuilder.swift # 「一键求助」的状态快照 + 提问模板
│   │   └── AiChatModel.swift      # 对话状态机 + 设置保存（key 走 Keychain）
│   └── UI/
│       ├── RootView.swift         # 底部 5 Tab + 顶部 AI 按钮
│       ├── Components.swift       # 长按按钮 / 提示条 / 设备行 / 特征行 / 识别行
│       ├── ConsoleView.swift      # 控制页（含指令编辑）
│       ├── SignalView.swift       # 识别页（含打分详情 sheet）
│       ├── DebugView.swift        # 调试页（只读枚举 + 手动 HEX）
│       ├── EnumWizardView.swift   # 枚举 / 找信号向导（只读）
│       ├── SmartView.swift        # 智能页（靠近自动开闸）
│       ├── LogView.swift          # 日志页（导出用 ShareLink）
│       └── AiChatView.swift       # AI 调试助手 + 设置页
├── tools/generate_project.py      # 重新生成 project.pbxproj 的脚本
└── tools/validate.py              # 结构自检脚本（python3 tools/validate.py）
```

### 页面结构（与安卓 v4 对齐）

| 位置 | 内容 |
| --- | --- |
| 底部 Tab 1 **控制** | 扫描开关（30 秒自动停）、长按 1.5 秒开闸 / 关闸、触发识别、靠近自动开/关、指令编辑、设备列表（连接 / 断开 / 备注 / 重新搜索） |
| 底部 Tab 2 **识别** | 模拟测试开关 + 样本组、判定阈值（目标 80 / 疑似 50 / RSSI 下限 -90）、打分排序列表、打分详情、白名单 |
| 底部 Tab 3 **调试** | 枚举 / 找信号向导入口、GATT 服务与特征列表（读 / 订阅通知）、手动十六进制试写 |
| 底部 Tab 4 **智能** | 靠近自动开闸：开关、阈值 -65 dBm、连续 3 次、冷却 60 秒、未连接时允许自动连接、当前状态 |
| 底部 Tab 5 **日志** | 最近 500 条，TX 蓝 / RX 绿 / ERR 红，清空 + 导出 |
| 顶部栏右侧 **AI** | 打开「AI 调试助手」整屏 Sheet（设置 / 一键求助 / 清空） |

底 Tab 正好 5 项，AI 入口放顶栏，**不占第 6 个 Tab**（安卓 v3 那个坑不再犯）。

---

## 2. BLE 占位参数在哪改（重要）

代码里所有 UUID 与指令字节都是**占位值**，跟真实道闸无关，三种改法任选：

1. **App 内改（推荐）**：控制页 →「指令编辑（服务 / 特征 UUID、指令字节）」→ 逐条改「服务 UUID / 特征 UUID / 写入方式 / 指令字节」→ 保存。另有「按当前连接填入 UUID」按钮，会把已枚举到的第一个可写特征填进四条指令；「恢复占位默认值」可回退。
2. **源码里改默认值**：`GateRemote/Models/CommandSpec.swift`
   - `placeholderService = "0000FFE0-0000-1000-8000-00805F9B34FB"`
   - `placeholderCharacteristic = "0000FFE1-0000-1000-8000-00805F9B34FB"`
   - `defaults()` 里四条指令 `open / close / trigger / autoOpen` 的 `payloadHex`（默认 `01 00` / `02 00` / `03 00` / `04 01`）
3. **对着实测核对**：调试页 →「枚举 / 找信号向导」选自己的设备，连接后看每个特征的 `properties`（读 / 写 / 无响应写入 / 通知 / 指示）和 `capabilities`，再回来填。**写不进去时先看写入方式**：`properties` 只有 `writeWithoutResponse` 却选了「有响应写入」，App 会直接拦下并提示。

其它可调参数：识别阈值 `Models/Configs.swift` 的 `IdentifyConfig`（80 / 50 / -90）、自动开闸 `SmartConfig`（-65 / 3 次 / 60 秒），也可以在「识别」「智能」页里调，存本机 UserDefaults。长按秒数 `GateModel.longPressSeconds = 1.5`。

---

## 3. AI key 填在哪 / 接口怎么走

- **填在哪**：App 里进「AI」（顶栏右上角）→「设置」→ 三栏：接口地址（默认 `https://openminds.one/v1`，会自动补 `/responses`）、模型名（默认 `gpt-6.1-sol`）、**API Key**。填完点「保存」。
- **存哪**：Key 走 **Keychain**（`Core/Keychain.swift`，service `com.dazha.blegate`，`kSecAttrAccessibleAfterFirstUnlock`），不写 UserDefaults 明文，**源码里没有任何 key / secret**，日志和对话内容里也不会带出去。设置页默认用 `SecureField` 遮罩，可点「显示」临时查看。
- **请求格式**：`POST {baseUrl}/responses`，`stream: true`，body 字段 `model` / `instructions`（系统提示词）/ `input`（`[{role, content}]`），header `Authorization: Bearer <key>`，`Accept: text/event-stream`；超时 connect/write 30 秒、整体 180 秒。按 SSE 逐行解析 `data:`，识别 `response.output_text.delta`（也兼容 Chat Completions 的 `choices[0].delta.content`）。
- **一键求助**：`AiContextBuilder` 会把蓝牙状态、扫描到的设备（标识 / 名称 / RSSI / 识别分 / 命中项 / 服务 / 厂商数据）、GATT 特征、指令表、阈值、最近 120 行日志整理成快照发给模型（上限 16000 字），后面跟一段固定提问模板。**快照里不含任何密钥。**

---

## 4. 在云端 Mac 上编译打包（未签名 IPA）

沙箱无 Swift 工具链，所以本工程**只交付源码**，编译请在 Mac 上做（GitHub Actions 的 `macos-latest` runner 免费可用）。

```bash
# 1) 未签名构建（不需要开发者账号、不需要证书）
xcodebuild \
  -project GateRemote.xcodeproj \
  -scheme GateRemote \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  -derivedDataPath build

# 2) 打成 TrollStore 能装的未签名 IPA
mkdir -p Payload && cp -R build/Build/Products/Release-iphoneos/GateRemote.app Payload/
zip -rq blegate-ios-unsigned.ipa Payload && rm -rf Payload
```

注意事项：

- **Xcode 版本**：`project.pbxproj` 用 `objectVersion 56`，Xcode 14 及以上可直接打开；runner 选 Xcode 15 也行。
- **打不开工程时走兜底**：`brew install xcodegen && xcodegen generate`（用仓库里的 `project.yml` 重新生成一份工程），然后照上面的命令编译。
- **部署目标**：`IPHONEOS_DEPLOYMENT_TARGET = 16.0`（你的 iPhone 14 Pro / iOS 16.2 能装）。若目标机系统更低，把该值调到 15.0 也可以，用到的 `NavigationStack` / `ShareLink` / `TextField(axis:)` / `LabeledContent` 需要 iOS 16。
- **签名两套二选一**：① 你有 Mac 就直接 `codesign` 或 Xcode 正常签名 + 真机调试；② 走 **TrollStore**（iOS 15.0–16.6.1，你的 16.2 在范围内）装**未签名** IPA，用上面 `CODE_SIGNING_ALLOWED=NO` 的产物即可，永久签名、不需要账号。
- **一定要带 `-sdk iphoneos`**（或让 Xcode 选真机 SDK），不要用模拟器 SDK 出包。
- **`Info.plist`**：已按直写文件方式提供（`GENERATE_INFOPLIST_FILE = NO`），里面已有 `NSBluetoothAlwaysUsageDescription` 文案「用于扫描并连接你自己的道闸设备，长按按钮遥控开闸。」。第一次运行一定要允许蓝牙权限，否则扫描、连接全部空转。
- **日志落盘位置**（排查问题用）：App 沙盒 `Documents/logs/blegate-yyyyMMdd.log`。

---

## 5. iOS 与安卓 v4 的能力差异（如实说明）

| 项目 | 安卓 v4 | iOS 版 |
| --- | --- | --- |
| 设备标识 | 真实 MAC | `CBPeripheral.identifier`（系统 UUID 字符串，界面标注「iOS 不显示真实 MAC」） |
| 原始广播 PDU | 可读 | CoreBluetooth 不提供，广播片段用**厂商数据**近似替代 |
| 外观 Appearance | 可读 | 不提供，界面显示「iOS 不提供」 |
| MAC 打分规则 | 「MAC 完全一致」100 分 | 换成「设备标识一致」100 分（`TargetProfile.mac` 字段保留但为 nil） |
| 厂商 ID / 厂商数据 / 服务 UUID / 名称 / RSSI | 有 | 有，可直接用 |
| 长按 1.5 秒开闸 | 有 | 有（`LongPressGateButton`，松手太早给提示） |
| 底 5 Tab + 顶部 AI 按钮 | 有 | 有 |
| 靠近自动开闸 | 有 | 有（默认关闭，`SmartConfig`） |
| 日志 500 条 + 落盘 | 有 | 有 |

打分规则（与 v4 对齐）：设备标识 100 / 名称命中 40 / 多服务命中 40、单服务命中 30 / 厂商 ID 25 / 厂商数据前缀 25 / 原始广播前缀 20；阈值 目标 ≥80、疑似 ≥50，RSSI 低于 -90 直接判「信号过弱」。

---

## 6. 当前状态与下一步

- 已完成：iOS 源码工程（27 个 Swift 文件 + 工程文件 + scheme + 图标 + 两个工具脚本）、本说明文档。
- 未做（按你的要求）：**没有**尝试签名、**没有**产出 IPA（编译打包留给云端 Mac 链路）、**没有**动 v1 / v4 的安卓产物。
- 沙箱结构自检结果：工程引用完整（27/27 Swift 文件、scheme 的 `BlueprintIdentifier` 与 target 一致）、所有 Swift 文件定界符平衡、无 heredoc 残留。
- 编译链路打通后（GitHub 授权 + macOS runner + 写 workflow），第一件事是跑一次**未签名构建 → 出未签名 IPA → TrollStore 安装验证**。
