# DSH iOS

## 中文

### 简介

DSH iOS 是 [DeepSeek Harness（DSH）](https://github.com/deepseek-ai/deepseek-harness) 的原生 SwiftUI iOS 客户端，目标是在 iPhone / iPad 上远程连接并操作桌面端运行的 DSH（会话、聊天、审批与插件管理）。

当前仓库完成了 **M0–M1** 里程碑：协议基础、局域网 / Relay 配对、连接与自动重连、主机在线探测，以及主机列表和配对界面。会话与插件管理会在后续里程碑中实现。

### 当前已实现（M0–M1）

- **协议层**：RPC 请求 / 响应信封、状态码与网关错误映射、DSH 启动链接解析、Relay 配对载荷严格校验。
- **安全与凭据**：Keychain 保存配对凭据；证书 DER 提取 SPKI 后做 SHA-256 固定，指纹不匹配时拒绝连接且不回落系统 CA。
- **配对与连接**：局域网用启动链接 token 换 Cookie；Relay 通过 `relay/health` 与 `relay/pair` 配对；WebSocket mux 完成 `$events` ready 握手。
- **重连与在线状态**：指数退避（500ms × 2^n，上限 10s，带抖动）自动重连；区分在线、离线、本机无网络、需要认证、禁止访问、证书不匹配。
- **主机管理界面**：主机列表、在线状态徽标、添加局域网主机 / Relay 配对，点击主机建立连接并显示连接阶段。
- **工程与测试**：Swift 6、iOS 16+、XcodeGen 管理工程；无第三方依赖；57 个单元测试在 GitHub Actions 的 macOS runner 上构建并通过。

### 环境要求

- macOS + Xcode 16 或更高版本（构建与测试必须；Linux 环境无法编译 iOS 工程）
- iOS 16.0 及以上
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）

### 构建与测试

```bash
# 生成 Xcode 工程（DSH.xcodeproj 由 XcodeGen 生成，不提交到仓库）
xcodegen generate

# 命令行构建与测试
xcodebuild build \
  -project DSH.xcodeproj \
  -scheme DSH \
  -destination 'platform=iOS Simulator,name=iPhone 16'

xcodebuild test \
  -project DSH.xcodeproj \
  -scheme DSH \
  -destination 'platform=iOS Simulator,name=iPhone 16'
```

也可以 `open DSH.xcodeproj` 后在 Xcode 中运行。`DSH/Info.plist` 由 `project.yml` 生成并被 `.gitignore` 忽略。

### 目录结构

```text
DSH/
├── App/                 # 应用入口
├── Core/
│   ├── Protocol/        # RPC 信封、错误、链接与配对载荷解析、JSONValue
│   ├── Security/        # Keychain 凭据存储、SPKI 证书固定
│   ├── Transport/       # HTTP 客户端、局域网与 Relay 配对客户端
│   ├── Rpc/             # Mux 连接、主机连接器、退避与连接监督器
│   ├── Hosts/           # 主机模型与本地存储
│   └── Liveness/        # 网络状态与主机在线探测
└── Features/
    └── Hosts/           # 主机列表与添加主机界面
DSHTests/                # 单元测试与测试替身
docs/superpowers/        # 设计文档与实施计划
```

### 文档

- 设计文档：[docs/superpowers/specs/2026-12-21-dsh-ios-design.md](docs/superpowers/specs/2026-12-21-dsh-ios-design.md)
- M0–M1 实施计划：[docs/superpowers/plans/2026-12-21-dsh-ios-m0-m1.md](docs/superpowers/plans/2026-12-21-dsh-ios-m0-m1.md)

### 使用说明

1. 在电脑上启动桌面端 DSH（例如 `npx @deepseek-ai/dsh web`）。
2. 在 App 中点击“添加主机”，粘贴启动链接（局域网）或 Relay 配对码（二维码 JSON）。
3. 添加后主机列表会显示在线状态；点击主机即可建立 mux 连接，断线后会自动重连。

M1 的模拟器 / 真机手工联调（本机桌面 `dsh web` 与 Relay 插件）需要在 Mac 上进行。

### 路线图

- **M2**：会话列表、聊天流、工具调用折叠、审批 / 提问 / 计划确认、手机端新建任务。
- **M3**：插件列表、安装 / 启停 / 卸载，安装进度与脚本审批提示。
- **M4**：多主机、诊断日志、体验打磨与 TestFlight 打包。

### 说明

- `.github/workflows/ios-ci.yml` 在 `macos-15` 上使用 XcodeGen 生成工程并运行构建与测试；CI 使用免证书、免账号的模拟器 ad-hoc 签名，因为未签名模拟器 App 无法访问 Keychain。
- 本仓库不是 DeepSeek 官方项目；协议实现参考了公开的 DSH 网关与社区文档。

---

## English

### Overview

DSH iOS is a native SwiftUI iOS client for [DeepSeek Harness (DSH)](https://github.com/deepseek-ai/deepseek-harness). It aims to let you connect to a desktop DSH instance from iPhone / iPad and remotely operate it (sessions, chat, approvals, and plugin management).

This repository implements milestone **M0–M1**: protocol foundations, LAN / Relay pairing, connection handshake with automatic reconnect, host liveness probing, and host list / pairing screens. Sessions and plugin management are planned for later milestones.

### What Is Implemented (M0–M1)

- **Protocol layer**: RPC request/response envelopes, HTTP status and gateway error mapping, DSH launch-link parsing, strict Relay pairing payload validation.
- **Security & credentials**: pair credentials stored in Keychain; certificate DER is parsed to SPKI and pinned with SHA-256. A mismatched fingerprint is rejected and never falls back to system CA validation.
- **Pairing & connection**: LAN exchanges a launch token for a session cookie; Relay pairs via `relay/health` and `relay/pair`; the WebSocket mux completes the `$events` ready handshake.
- **Reconnect & liveness**: exponential backoff (`500ms × 2^n`, capped at 10s, with jitter); distinct states for online, offline, device offline, authentication required, forbidden, and certificate mismatch.
- **Host management UI**: host list with status badges, add-LAN-host / Relay pairing forms, tap a host to connect and see the connection phase.
- **Build & tests**: Swift 6, iOS 16+, XcodeGen-managed project, no third-party dependencies; 57 unit tests build and pass on a GitHub Actions macOS runner.

### Requirements

- macOS with Xcode 16 or later (required for building and testing; iOS projects cannot be built on Linux)
- iOS 16.0+
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

### Build & Test

```bash
# Generate the Xcode project (DSH.xcodeproj is generated and not committed)
xcodegen generate

# Build and test from the command line
xcodebuild build \
  -project DSH.xcodeproj \
  -scheme DSH \
  -destination 'platform=iOS Simulator,name=iPhone 16'

xcodebuild test \
  -project DSH.xcodeproj \
  -scheme DSH \
  -destination 'platform=iOS Simulator,name=iPhone 16'
```

You can also run `open DSH.xcodeproj` and use Xcode. `DSH/Info.plist` is generated from `project.yml` and ignored by `.gitignore`.

### Project Layout

```text
DSH/
├── App/                 # App entry point
├── Core/
│   ├── Protocol/        # RPC envelopes, errors, link/pairing payloads, JSONValue
│   ├── Security/        # Keychain credential store and SPKI certificate pinning
│   ├── Transport/       # HTTP client, LAN and Relay pairing clients
│   ├── Rpc/             # Mux connection, host connectors, backoff, supervisor
│   ├── Hosts/           # Host model and local store
│   └── Liveness/        # Network status and host liveness probing
└── Features/
    └── Hosts/           # Host list and add-host UI
DSHTests/                # Unit tests and test doubles
docs/superpowers/        # Design spec and implementation plan
```

### Documentation

- Design spec: [docs/superpowers/specs/2026-12-21-dsh-ios-design.md](docs/superpowers/specs/2026-12-21-dsh-ios-design.md)
- M0–M1 implementation plan: [docs/superpowers/plans/2026-12-21-dsh-ios-m0-m1.md](docs/superpowers/plans/2026-12-21-dsh-ios-m0-m1.md)

### Usage

1. Start DSH on your computer (for example, `npx @deepseek-ai/dsh web`).
2. In the app, tap "添加主机" and paste the launch link (LAN) or Relay pairing payload (QR JSON).
3. The host list shows liveness status; tap a host to open the mux connection. Reconnection happens automatically after disconnects.

Manual M1 acceptance (simulator/device with local desktop `dsh web` and a Relay plugin) needs to be run on a Mac.

### Roadmap

- **M2**: session list, streaming chat, tool-call folding, approval / question / plan confirmation, creating new tasks from the phone.
- **M3**: plugin listing, install / enable / disable / uninstall, install progress and script approval prompts.
- **M4**: multiple hosts, diagnostics log, polish, and TestFlight packaging.

### Notes

- `.github/workflows/ios-ci.yml` generates the project with XcodeGen and runs build and tests on `macos-15`; CI uses account-free simulator ad-hoc signing because unsigned simulator apps cannot access Keychain.
- This repository is not an official DeepSeek project; the protocol implementation references the public DSH gateway and community documentation.
