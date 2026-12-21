# DSH iOS 客户端设计文档

日期：2026-12-21
仓库：`AsenONEASD/Dsh-ios`
状态：待确认

## 1. 背景与意图

DeepSeek Harness（DSH，`deepseek-ai/deepseek-harness`）是 DeepSeek 开源的 AI Agent Harness，基于 Cordis 的“一切皆插件”架构，以桌面应用或本地 Web UI（`npx @deepseek-ai/dsh web`，默认 `127.0.0.1:3080`）运行。模型、工具、技能、会话、存储、调度、UI 均以插件形式组合。

本项目要做一个 **原生 iOS 客户端**，让用户在 iPhone / iPad 上：

1. 远程连接并操控桌面端运行的 DSH（查看会话、对话、审批命令、回答问题）；
2. 在 App 内浏览、安装、启停、卸载 DSH 插件。

现有开源方案都留有缺口，这是本项目存在的理由：

- `sorsama/deepseek-harness-mobile`（MIT）：Android 为主 + iOS beta，KMP `core` + Compose Multiplatform。协议文档 `docs/PROTOCOL.md` 是最重要的参考；其 iOS beta 明确缺少插件管理、Settings、选模型/预设、斜杠命令、子代理、文件/轨迹、通知。
- `everettjf/dsh-ios`（GPL-3.0）：用 iSH-ARM64 在设备上本地跑完整 DSH，实验性、性能受限、不上架，不满足“远程操控桌面端”。
- `ZSeven-W/dsh-ios`：方向相反（DSH 控制 iOS 模拟器），不相关。

当前仓库状态：项目骨架已从 `HelloIOS` 重命名为 `DSH`（target、目录、scheme、测试 target、Bundle ID `com.asenoneasd.dsh`），保留 `project.yml` + 源码 + 单测与 GitHub Actions `iOS CI`（`macos-15` runner，`xcodegen` → `xcodebuild build` → `xcodebuild test`，`CODE_SIGNING_ALLOWED=NO`），首次 CI 已通过。领域功能尚未开发。

## 2. 目标、非目标、反目标

### 目标

1. **连接与在线检测**：支持局域网直连（启动链接 token 换 Cookie）与 Relay 配对（pair code + Bearer + TLS 证书固定），具备握手确认与指数退避重连；**能检测桌面端 DSH 是否在线**，区分在线、离线、需重新配对、证书异常等状态。
2. **远程操控**：会话列表、会话跟随、流式消息、工具调用折叠、停止生成、审批 / 提问 / 计划确认卡片；**可在手机上新建会话发起新任务**（选择工作区、Agent/预设，可选模型，再发送首条指令）。
3. **插件管理**：查看已装 Bundle / 插件 / 插件源，安装（含进度、等待、取消、脚本审批提示）、启用/禁用、更新、卸载。
4. **工程质量**：原生 SwiftUI，iOS 16+，Swift 6 严格并发；核心协议层有单元测试与 golden fixtures；CI 在公开仓库免费的标准 macOS runner 上通过。

### 非目标（首版不做）

- Android 客户端、Web 客户端、在 iOS 本地运行 DSH（Node/沙箱不被允许，iSH 方案不考虑）。
- 终端、文件浏览/预览、子代理、后台通知、模型提供商/技能配置页、斜杠命令补全、附件上传。（新建任务时选择已有模型/预设属于目标，不在此限。）
- 多用户/团队/账号体系。

### 反目标（即使能做也算失败）

- 用 WKWebView 套壳 Web UI 充当主要体验。
- 复制 GPL-3.0 项目代码。
- 把服务端状态当成本地数据库来维护，导致与宿主不一致。
- 日志中泄露 token、Cookie、证书内容。
- 证书指纹不匹配时静默回落到系统 CA 校验。
- 插件安装结果未知时显示为成功。

## 3. 约束

- **协议基线**：harness `0.2.2-rc.5`（`dsh-v0.2.2-rc.5`），兼容 `0.2.3-alpha` 的已知变更；不查询版本号，靠能力探测（HTTP 404 / `gateway/invocation-unavailable` → 能力不可用）与形状适配区分新旧。
- **传输与鉴权**：
  - 一元调用 `POST /api/<namespace>/<method>`，信封 `{"type":"client-request","rpcId":"<uuid>","method":"...","payload":{"args":{...}}}`，`args` 键名必须与宿主方法参数名逐字一致（如会话类为 `agentId`，`session/list` 参数名为 `_request`）。
  - 流式通道 WebSocket `/api/remote.mux`；就绪条件 = socket 打开（3s 预算）且 `$events` 流返回 `ready` 帧（5s）。
  - 局域网：`GET /?token=<launch token>` 换签名 Cookie；所有 `/api` 请求与 mux 升级携带 Cookie；不发送 `Origin` 头；路由相对 proxy root 解析。
  - Relay：`GET /relay/health`、`POST /relay/pair`（`Content-Type: application/json`，body `{"code","name"}`，均不跟随重定向）→ `{deviceId, token, expiresAt, fingerprint?}`；之后所有请求含 mux 升级带 `Authorization: Bearer <token>`；App 不带 harness Cookie；`fingerprint` 存在时按叶子证书 SPKI DER 的 SHA-256（base64）做证书固定，替代 CA 校验。
  - 状态码语义：401 未认证（需重新配对）、403 Host/Origin 被拒、404 能力不可用，均不当作传输故障。
- **插件管理 RPC**（`pluginManager`）：`listBundles`、`listPlugins`、`registries`、`inspect`、`installBundle`、`waitForInstall`、`cancelInstall`、`setBundleEnabled`、`setPluginEnabled`、`removeBundle`。Bundle 开关用 `name`，插件开关用 `id`；安装默认禁用；非 `link:` 源 `saveExact: true`；重复安装报 `already-installed`；`installId` 跨重启持久化；安装/恢复无普通 RPC 读超时；恢复回执缺失视为未知。精确参数以 harness `packages/api/*/src/types.ts` 为准。
- **iOS 平台**：沙箱不能跑 Node；局域网 HTTP 需要 `NSAllowsLocalNetworking` 与 `NSLocalNetworkUsageDescription`；Relay 使用自定义 TLS 校验。
- **成本**：公开仓库 + GitHub Actions 标准 macOS runner，编译/测试零成本；不引入付费依赖。
- **许可证**：可参考 MIT 的 sorsama 协议文档与设计并保留声明；禁止拷贝 GPL-3.0 代码。

## 4. 方案比较

| 方案 | 做法 | 取舍 | 结论 |
|---|---|---|---|
| A. 原生 SwiftUI 自研 | 在现有仓库上用 SwiftUI + `URLSession` + `CryptoKit` 实现传输/RPC/UI | 可控、体积小、上架友好、协议适配灵活；需自己实现协议层 | **已选**（用户确认） |
| B. 基于 sorsama 的 KMP 改造 | 移植 KMP `core` + Compose Multiplatform UI | 可复用其传输/协议代码（MIT）；但工程重、依赖 Kotlin、iOS beta 本身有缺口 | 不选 |
| C. WKWebView 外壳 | 加载桌面端 Web UI 并做远程代理 | 最快；插件管理和移动体验受网页限制，上架有风险 | 不选 |

## 5. 设计

### 5.1 架构分层

```
┌─────────────────────────── SwiftUI Features ───────────────────────────┐
│  Connect/配对  │  Sessions  │  Chat & 审批  │  Plugins  │  Settings/诊断 │
└───────────────▲────────────────────────────────────────────────────────┘
                │ @Observable Store / AsyncStream
┌───────────────┴──────────────────────────── Core ──────────────────────┐
│  Domain Models（Envelope / Session / Stream / Plugin / Approval ...）   │
│  RpcClient        一元调用信封编解码、错误映射、能力降级                  │
│  MuxConnection    /api/remote.mux、$events ready、流复用、重连状态机      │
│  Transport 层     LanTransport（token→Cookie） / RelayTransport（Bearer+SPKI pin）│
│  Keychain / 本地缓存 / 脱敏日志                                          │
└──────────────────────────────────────────────────────────────────────────┘
```

### 5.2 连接与配对

- **局域网直连**：解析用户粘贴/扫码的 DSH 链接（baseURL、root path、token）→ `GET /?token=` 换 Cookie → 打开 mux 并等 `$events` ready → 拉取基线（`session/control`、`workspace/follow`、会话列表）。
- **Relay**：输入/扫码配对信息（url、code、可选 fingerprint）→ health → pair → Keychain 保存凭据 → 所有请求带 Bearer，mux 升级同样带 → 按 fingerprint 固定证书。指纹变化报 `tlsPinMismatch`，引导重新配对，绝不回落 CA。
- **重连状态机**：断线后指数退避 `500ms × 2^n`、上限 10s、带抖动；新 generation 重建 `$events`、重拉全部基线、重开当前会话快照。
- **在线检测（Host liveness）**：
  - **已连接时**：以 mux socket 存活 + `$events` 未结束为在线依据，并周期性 WebSocket ping（默认约 20s 间隔、5s 超时）；`$events` 结束或 ping 超时即进入重连/离线判断。
  - **未连接时**（主机列表、App 回到前台、用户手动刷新）：对已保存主机做约 3s 短超时探测。Relay 先 `GET /relay/health`，再检查 Bearer 会话与证书 pin；局域网用轻量 HTTP 探测（GET/HEAD host 根路径或只读接口，具体探针在 M1 对 `dsh web` 实测确定）。
  - **网络区分**：`NWPathMonitor` 区分“本机无网络”和“主机不可达”，避免误报宿主离线。
  - **触发时机**：App 前台、进入主机列表、下拉刷新、配对完成；首版不做后台常驻轮询。
  - **状态模型**：`HostReachability { unknown, checking, online, offline, noNetwork, authRequired, forbidden, tlsPinMismatch }`；最近在线时间存在 `HostProfile.lastSeenAt`。
- **错误分类**：`unauthenticated` / `forbidden` / `capabilityUnavailable` / `tlsPinMismatch` / `transportFailure`，UI 给出不同处置提示。

### 5.3 协议层

- `RpcClient`：构造/解析信封，`rpcId` 对账，统一 `RpcError` 映射。
- `MuxConnection`：客户端发 `open`/`cancel`，服务端回 `item`/`end`，按 `streamId` 分发 `AsyncStream`；`$events` 为全局事件流；助手输出展开为 reasoning / text / toolCall。
- 每个 domain（会话、模型、插件）独立 Decoder，在 Decoder 内归一化新旧字段（如 `projection` 单 `key/value` → `changes[]`；模型目录 `session/modelCatalog` → `models/catalog`）；未知事件类型跳过，未知字段忽略。
- 方法精确参数名与可选字段封在 Codec 内，随 harness 协议演进而改。

### 5.4 新建任务流程（手机端发起）

1. **目录基线**：连接后除会话基线外，按需读取 `workspace/follow`（工作区列表）、`agentPresets/list`（Agent/预设）、`models/catalog`（可用模型及默认值）；任一项不存在按能力不可用降级。
2. **权限判定**：宿主可能通过访问能力快照禁止远端新建会话（官方 Web 端以 `session/create` 权限决定是否显示“新建会话”）；检测到不允许时隐藏入口并说明原因。
3. **创建与进入**：调用 `session/create`（已确认存在该 RPC；精确参数以 `packages/api/*/src/types.ts` 为准）创建工作区/Agent/模型组合的新会话，随后用 `session/follow` 订阅并发送首条 `session/prompt`（带发送方生成的 `requestId`）。
4. **失败处理**：创建被拒、目录缺失或宿主版本不支持时保留用户填写的草稿，不自动重试造成重复会话。

### 5.5 核心模型与数据层

- 主要类型：`RpcRequest<Args>`、`HostProfile`（局域网/Relay 模式）、`HostReachability`、`ConnectionPhase`、`SessionSummary`、`AssistantStreamEvent`、`ToolCallCard`、`ApprovalRequest` / `UserQuestion`、`Workspace` / `AgentPreset` / `ModelCatalog`、`NewSessionDraft`、`PluginBundle` / `PluginEntry`、`InstallJob`。
- 并发：`Transport`、`RpcClient`、`MuxConnection` 为 `actor`；UI 为 `@MainActor ObservableObject` Store（兼容 iOS 16）；依赖注入 Transport 协议便于测试。
- **数据层**（用户确认走“先了解项目”，本设计给出默认方案）：宿主是唯一事实来源，不建业务数据库。Keychain（`AfterFirstUnlockThisDeviceOnly`）保存 Cookie、Relay token、deviceId、证书指纹；本地仅缓存主机列表、最近会话、草稿与 UI 偏好（文件/UserDefaults）；首版不引 SwiftData。日志统一脱敏。

### 5.6 插件管理流程

| 动作 | RPC | 要点 |
|---|---|---|
| 列表 | `listBundles` / `listPlugins` / `registries` | 已装 Bundle、内部插件、可用插件源 |
| 详情 | `inspect` | 安装前展示信息与脚本/权限提示 |
| 安装 | `installBundle` | 官方目录用 `installTarget`；非 `link:` 源 `saveExact: true`；默认禁用；重复报 `already-installed` |
| 等待/取消 | `waitForInstall` / `cancelInstall` | 无普通读超时；`installId` 跨重启持久化 |
| 启停 | `setBundleEnabled {name}` / `setPluginEnabled {id}` | 参数名按宿主规定 |
| 更新 | 移除旧 Bundle 后安装新版本 | 保留请求的启用状态 |
| 卸载 | `removeBundle` | 回执缺失视为未知，不显示成功 |

安装期间 UI 展示进度、脚本审批（列出的包名显式确认）、可取消、恢复状态。

### 5.7 页面

1. 主机/配对页：已保存主机列表展示在线状态徽标与最近在线时间；支持粘贴链接、扫码、手动输入、连接进度、错误诊断。
2. 会话列表：顶部显示当前主机的在线状态（在线/离线/需重新配对/证书异常），支持下拉重新探测；按最近更新排序，区分运行中/等待处理；提供“新建任务”入口（受 `session/create` 权限控制）。
3. 新建任务页：选择工作区、Agent/预设、可选模型，填写首条指令并发送。
4. 聊天页：流式回复、工具调用折叠、停止、审批/提问/计划确认卡片。
5. 插件页：已安装 / 可安装 / 安装任务；详情含启停、卸载、风险提示。
6. 设置/诊断页：多主机切换、重连、在线探测结果与耗时、脱敏日志、协议能力列表。

### 5.8 工程结构与构建

- `HelloIOS` 已重命名为 `DSH`（target、目录、scheme、测试 target `DSHTests`）；Bundle ID `com.asenoneasd.dsh`，显示名 `DSH`，iOS 16+，Swift 6。
- 目录：`DSH/App/`、`DSH/Core/{Protocol,Transport,Rpc,Security}/`、`DSH/Features/{Connect,Sessions,Chat,Plugins,Settings}/`、`DSH Tests/`。
- 构建继续用 XcodeGen（`project.yml`）生成 `.xcodeproj`；`.xcodeproj`、`build/` 等保持忽略。
- CI 沿用 `.github/workflows/ios-ci.yml`：`xcodegen generate` → 探测可用 iPhone 模拟器 → `xcodebuild build` → `xcodebuild test`，`CODE_SIGNING_ALLOWED=NO`。

### 5.9 里程碑与验收

| 阶段 | 内容 | 验收 |
|---|---|---|
| M0 | 工程重命名为 DSH；Protocol 模块（信封、错误映射、核心 DTO）；golden fixture 测试 | CI `build + test` 通过 |
| M1 | 局域网 + Relay 配对、Keychain、SPKI pinning、mux ready、重连状态机、**主机在线检测**、配对/主机列表页面 | 模拟器连上本机 `dsh web` 进入 ready；断网后自动恢复；关闭桌面端 `dsh web` 后主机列表在探测周期内显示离线，重新启动后恢复在线 |
| M2 | 会话列表、`session/control`/`follow`、聊天流、工具折叠、停止、审批/提问/计划确认；**新建任务**（`session/create` + 工作区/Agent/模型目录 + 首条指令） | 手机新建会话（选工作区/Agent）发起任务，看到流式回复，能审批一次命令 |
| M3 | 插件列表/详情/安装/等待/取消/启停/卸载，进度与脚本审批提示 | App 内安装一个插件并启停、卸载成功 |
| M4 | 多主机、诊断日志、体验打磨、TestFlight 打包（需 Apple 开发者账号） | 可交付安装包 |

### 5.10 测试策略

- 协议层：依据 `PROTOCOL.md` 与官方 `types.ts` 构造 golden JSON fixtures，覆盖编解码与新旧兼容。
- 传输/状态机：`URLProtocol` 模拟 HTTP、内存 mux 模拟 WebSocket；覆盖 401/403/404、断线重连。
- 新建任务：目录加载、权限禁用 `session/create`、创建失败保留草稿、`requestId` 去重。
- 在线检测：探测成功/超时、无网络 vs 主机不可达、401/403、Relay health 失败、证书指纹不符、状态迁移与刷新去抖。
- Relay：自签证书测试 SPKI pin 成功/失败/轮换。
- 插件：`installBundle → waitForInstall → setBundleEnabled → removeBundle` 状态机单测。
- 端到端（手动）：本机 `npx @deepseek-ai/dsh web` + Relay 插件，在 Mac 模拟器联调。

## 6. 已确认的关键决策

- **首版需要支持在手机端直接发起新任务**（2026-12-21 确认）：M2 包含新建会话、选择工作区/Agent（可选模型）、发送首条指令；相应补充工作区、Agent、模型目录的基线读取与 `session/create` 权限探测（见 5.4）。
- **需要检测桌面端 DSH 是否在线**（2026-12-21 确认）：主机列表与会话页展示在线状态，支持手动刷新与前台自动探测；区分在线、离线、需重新配对、证书异常、本机无网络（见 5.2）。

## 7. 构建者已定的取舍（可推翻）

- **命名与语言**：显示名 `DSH`、Bundle ID `com.asenoneasd.dsh`、首版中文界面；后续可调整/加多语言。
- **会话切换**：全局 `$events` 常驻，按会话保留轻量状态与待处理审批索引；只有当前会话保留完整消息流，切回时重拉快照。审批请求不会因切走而丢失。
- **多主机**：首版单活连接（切换主机即断开重连），多宿主并发留到 M4 之后评估。
- **Relay 证书**：仅当配对信息带 `fingerprint` 时 pin，且必须与配对响应一致，否则拒绝；无 `fingerprint` 时走正常 CA 校验，不做绕过（自签证书且无指纹会失败并给出提示）。
- **插件安装入口**：以宿主 `registries`/目录响应为准提供浏览与安装，同时保留高级入口手动输入包名/link；不内置硬编码市场。
- **插件更新**：首版不做自动版本检查；“更新”= 按同一来源/目标重新安装并保留启用状态。
- **协议资料**：以 harness 官方 `packages/api/*/src/types.ts`（基线 tag）为准，`sorsama/deepseek-harness-mobile` 的 `PROTOCOL.md` 仅作辅助；冲突以官方源码为准。提取的 golden fixtures 入库随 CI 测试，不在 CI 运行时联网拉取参考源码。
- **分发与账号**：M0–M3 只需模拟器构建与无签名测试；TestFlight / 上架与 Apple Developer Program 到 M4 再定。
- **Relay 桌面插件**：实现按文档化 Relay 协议（health / pair / Bearer / pin），M1 实测时从生态插件中选择一个抓包验证，配对载荷字段以实测为准。

## 8. 留给构建者的决定

- 从 harness 源码 `packages/api/*/src/types.ts` 核对 `session/create`、`pluginManager/*` 及各方法的精确参数名与返回形状，落入 Codec 与 fixtures。
- 新建任务页的默认值策略（无默认工作区/模型时的选择顺序）。
- UI 视觉风格、组件拆分与状态管理细节。
- 具体并发原语（actor 划分、流缓冲/背压策略）。
