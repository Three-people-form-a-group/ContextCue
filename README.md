# ContextCue

<p align="center">
  <strong>基于 HarmonyOS ArkTS 的智能场景提醒应用</strong><br/>
  在合适的时间、合适的地点，提醒用户完成合适的事情
</p>

<p align="center">
  <img alt="Platform" src="https://img.shields.io/badge/Platform-HarmonyOS-0A59F7?style=flat-square" />
  <img alt="Language" src="https://img.shields.io/badge/Language-ArkTS%20%2F%20ArkUI-3178C6?style=flat-square" />
  <img alt="API" src="https://img.shields.io/badge/API-24%20(Target%20SDK%2026.0.0)-2E7D32?style=flat-square" />
  <img alt="Bundle" src="https://img.shields.io/badge/Bundle-com.jyf.contextcue-5C6BC0?style=flat-square" />
  <img alt="Active Branch" src="https://img.shields.io/badge/Active%20Branch-develop-F57C00?style=flat-square" />
</p>

> **提示**：当前活跃集成主干为 [`develop`](../../tree/develop) 分支，所有最新功能、集成测试与打包工程均在 `develop` 上维护。

---

## 一、项目简介

日常生活中，遗忘往往与具体情境强相关：到了实验室才想起没带电脑、路过快递站忘记取件、或临近上课才意识到需要准备实验材料。**ContextCue** 是面向 HarmonyOS 平台研发的场景感知提醒应用（西安交通大学《移动应用开发》课程项目），将**时间提醒**、**地理围栏地点提醒**、**自然语言创建**与**课表自动排期**整合在同一套状态机与端口契约体系之下，帮助学生在教室、实验室、宿舍、快递站等多场景切换中可靠管理待办事项。

---

## 二、核心功能

### 1. 多维触发提醒（`TIME` / `LOCATION` / `BOTH`）
- **时间提醒（`TIME`）**：接入 HarmonyOS 系统代理提醒（`reminderAgentManager`），支持精确提前提醒、启动/回前台双对账，以及非阻断式前置通知授权与失败留证闭环。
- **地点提醒（`LOCATION`）**：内置常用地点管理（支持用当前位置快速保存、改名级联更新提醒快照、半径修改自动同步围栏），基于 GNSS 地理围栏与独立扩展进程 `FenceExtensionAbility` 实现双进程投递，应用进程被回收后依然可靠触发（V1 正式支持进入场景 `ENTER`，`EXIT` 仅在模型层预留）。
- **时间 + 地点联合提醒（`BOTH`）**：严格执行“时间已到 **且** 当前位于目标场景”的 AND 语义，主进程协调器与围栏扩展进程共享一致的时间门判定。

### 2. 自然语言创建（Debug / Release 双轨解析）
应用根据 hvigor 生成的 `BUILD_MODE_NAME` 自动切换解析引擎，在满足应用市场上架合规的同时保留完整课程演示能力：
- **Debug 构建（真实大模型链路）**：接入智谱 GLM（BYOK 本地沙箱凭证，支持设置页配置与连接测试），采用五键 JSON 契约 + ISO-8601 代码侧日历校验（防模型日期算术幻觉）+ 15s 超时预算；输出 `READY` / `NEEDS_CONFIRMATION` / `FAILED` 三态草稿，始终由用户确认后入库，并附显式 AI 生成标识。
- **Release 构建（纯离线规则引擎）**：自动装配 `RuleBasedParseService`，零云端大模型依赖，支持句子级中文数字时间抽取、已保存地点长名优先匹配及未匹配 `BOTH` 降级 `TIME` 语义，同时隐藏设置页 AI 配置区块与 AI 标识。

### 3. 课表自动排期（`TIMETABLE`）
- **多格式导入**：支持 JSON / CSV 文件导入及剪贴板表格直接粘贴，兼容西交教务表头、节次列、分段单双周解析，并提供折叠式导入教程与可调预设的作息校准器。
- **可靠台账管理**：课表与“课表→提醒”映射台账原子写入同一文件（`timetable.json`），支持启动串行自愈补排与孤儿清理；删除课表时仅移除待办项，保留已触发和已完成的历史提醒。

### 4. 持久化与交互体验
- 提醒、课表、场景与围栏映射全面落地本地持久化存储（文件仓储 + Preferences）。
- 支持提醒列表超时状态实时刷新、撤销已完成提醒（`COMPLETED → ACTIVE`）、编辑台表单强提示、边界回弹、滑动 Tab 下划线与触觉反馈。

---

## 三、总体架构与核心设计

### 1. 四层架构与端口契约隔离

项目采用“**四层架构 + 纯接口契约层 + 组合根统一组装**”设计，页面与业务逻辑完全不直接依赖底层系统 API，既实现模块解耦，又支持脱离真机运行离线单元测试：

```mermaid
flowchart TD
    UI["页面层 (ArkUI)<br/>ReminderList · ReminderEdit · ReminderDetail · SceneManage · Settings"]
    SVC["服务层<br/>ReminderService (状态机) · TimetableService · LocationSceneService · AIService"]
    PORT["契约层 (纯接口)<br/>TimeTriggerPort · LocationTriggerPort · ReminderNotificationPort · SceneResolver · TriggerEventSink"]
    ADAPT["适配层<br/>ReminderAgentTimePort · LocationReminderAdapter · ZhipuAIModelProvider / RuleBasedParseService · 文件仓储"]
    SYS["系统能力与外部服务<br/>reminderAgentManager · geoLocationManager 围栏 · notificationManager · GLM API"]

    UI --> SVC --> PORT --> ADAPT --> SYS
```

### 2. 统一数据模型与状态机

全项目共用唯一实体 `Reminder`，所有创建入口（手动 `MANUAL` / 自然语言 `AI` / 课表 `TIMETABLE`）均收敛至 `CreateReminderInput` 并由 `ReminderService` 在同一提醒的串行区内执行校验与状态流转：

```mermaid
stateDiagram-v2
    [*] --> ACTIVE: 创建 (MANUAL / AI / TIMETABLE)
    ACTIVE --> TRIGGERED: 触发通知成功
    TRIGGERED --> COMPLETED: 用户确认完成
    COMPLETED --> ACTIVE: 撤销完成 (清空触发/完成时间戳)
    ACTIVE --> DISABLED: 暂停 / 禁用
    DISABLED --> ACTIVE: 重新启用
```

- **投递与保存分离**：触发器注册失败时不回滚提醒保存，返回 `success: true` 与结构化 `warnings` 引导授权恢复，随后由回前台或页内即时对账（`reconcileOnAppForeground()`）自动补排。
- **双进程围栏 Fail-Closed 投递**：主进程注册围栏时通过 `FenceRegistryStore` 原子写入 `fenceId ↔ reminderId` 映射；设备越界时系统拉起独立扩展进程 `LocationFenceAbility`，先写持久预留记录再发送通知（`BOTH` 先过 `FenceDeliveryPolicy` 时间门），崩溃后由重启对账安全补投，防止漏投与重投。

---

## 四、目录结构

```text
ContextCue/
├── AppScope/                       # 应用级配置（包名 com.jyf.contextcue、版本与图标）
├── entry/
│   └── src/
│       ├── main/
│       │   ├── module.json5        # 模块权限、EntryAbility 与 LocationFenceAbility 声明
│       │   └── ets/
│       │       ├── ai/             # AI 契约、GLM Provider、解析/校验/映射及离线规则引擎
│       │       ├── app/            # 组合根（AppServices / IntegratedServices / DevelopmentServices）
│       │       ├── common/         # 通用工具与偏好配置（NotifyPref 等）
│       │       ├── components/     # 可复用 ArkUI 组件
│       │       ├── entryability/   # 应用生命周期入口与回前台对账钩子
│       │       ├── location/       # 场景目录、定位权限、GNSS 围栏适配与扩展进程实现
│       │       ├── model/          # 统一领域模型、枚举、校验与状态机规则
│       │       ├── pages/          # 业务页面（列表、编辑台、详情、草稿、地点管理、设置）
│       │       ├── reminder/       # 触发端口契约、TriggerCoordinator 与系统代理/通知适配器
│       │       ├── repository/     # 提醒仓储契约与文件持久化实现
│       │       ├── service/        # ReminderService 核心业务编排
│       │       └── timetable/      # 课表模型、JSON/CSV/粘贴解析、排期服务与文件仓储
│       └── test/                   # 全量单元测试套件（24 个测试模块）
├── docs/                           # 项目介绍、架构设计、公共接口冻结清单与语义决策台账
├── ai.config.local.example.json    # Debug 模式大模型本地配置示例（不含真实密钥）
└── build-profile.json5             # 工程构建与目标 SDK 配置
```

---

## 五、快速开始与构建

### 1. 开发环境要求
- **IDE**：DevEco Studio（内置 ArkTS 工具链、Hvigor 与 JBR）
- **SDK**：HarmonyOS 6.1.1（API 24 兼容 / Target SDK 26.0.0）
- **设备**：支持 phone 设备（模拟器或已配置调试签名的 HarmonyOS 真机）

### 2. 克隆与切换分支

```bash
git clone https://github.com/Three-people-form-a-group/ContextCue.git
cd ContextCue
git checkout develop
```

### 3. 配置 AI 凭证（仅 Debug 模式真实大模型联调需要）

本项目遵循 **BYOK（自带密钥）** 与**密钥绝不入库**原则，未配置真实密钥时 Debug 模式默认使用内置开发替身并提示配置：

1. 可直接参考根目录的 [`ai.config.local.example.json`](ai.config.local.example.json) 格式：
   ```json
   {
     "apiKey": "<你的智谱 API Key>",
     "endpoint": "https://open.bigmodel.cn/api/paas/v4/chat/completions",
     "model": "glm-5.3-flash",
     "timeoutMs": 15000
   }
   ```
2. 推荐在应用运行后的 **设置 → AI 与辅助** 页面直接填入配置并点击“测试连接”，凭证将安全保存于应用本地沙箱 `files/ai.config.local.json`。
3. 切勿将包含真实密钥的 `ai.config.local.json` 或签名私钥提交至 Git 仓库。

### 4. 命令行测试与构建

配置 DevEco Studio 命令行环境变量后，可执行以下命令：

```bash
# 运行全量本地单元测试
hvigorw test --no-daemon

# 构建 Debug HAP（包含完整 Zhipu GLM 链路与 AI 标识，适用于模拟器/真机调试）
hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon

# 构建 Release HAP / APP（自动切换离线规则解析引擎，适用于 AGC 上架流程）
hvigorw assembleHap --mode module -p product=default -p buildMode=release --no-daemon
hvigorw assembleApp --mode project -p product=default -p buildMode=release --no-daemon
```

> **签名说明**：本地 `signingConfigs` 不随仓库提交，如需真机安装或上架打包，请在 DevEco Studio 中配置自有调试/发布证书与 Profile（需包含代理提醒能力）。Debug 签名包与 Release 签名包不可直接覆盖安装，切换前请先卸载旧包。

---

## 六、权限说明

应用在 [`entry/src/main/module.json5`](entry/src/main/module.json5) 中按需声明以下系统权限：

| 权限名称 | 用途说明 |
| --- | --- |
| `ohos.permission.PUBLISH_AGENT_REMINDER` | 注册系统后台代理提醒，保障时间提醒到点准时触达 |
| `ohos.permission.APPROXIMATELY_LOCATION` | 获取模糊定位信息，用于地点管理与围栏基础定位能力 |
| `ohos.permission.LOCATION` | 获取精确定位，用于保存常去地点坐标与 GNSS 地理围栏触发 |
| `ohos.permission.INTERNET` | Debug 模式下调用大模型自然语言解析接口（Release 模式纯离线运行） |
| `ohos.permission.VIBRATE` | 关键交互操作提供轻量触觉反馈 |

---

## 七、分支与测试概览

### 1. 分支说明

| 分支 | 定位与状态 |
| --- | --- |
| `develop` | **活跃主集成线**：已合入公共架构、AI/规则双轨解析、UI/时间/通知/课表、地理围栏主链路及上架适配 |
| `feature-ui` | UI 页面、时间代理、通知授权与课表交互功能线（最新提交已全部合入 `develop`） |
| `feature-location` | 定位、场景与地理围栏功能线（含待合入的围栏注册表跨进程锁加固提交） |
| `feature-prediction` | 独立实验分支：AI 场景准备预测引擎原型（P1 数据层、P2 规则引擎、六道防打扰闸门与设置页入口，暂未合入上架主线） |
| `feature-ai` | 早期 AI 解析与模型接入历史功能线（核心成果已合入 `develop`） |
| `main` | 稳定发布主线：按阶段里程碑从 `develop` 同步，用于对外展示与稳定交付 |

### 2. 自动化测试基线
- `entry/src/test/` 下包含 24 个测试模块，覆盖统一模型、状态机、文件仓储、触发协调、真实 AI 解析契约、**31 条真实中文评测语料**（`AIEvalCorpus.test.ets`）、离线规则解析（`RuleBasedParse.test.ets`，10 项）、课表解析与自愈排期、地理围栏及双进程扩展逻辑。
- 中期基线（2026-11-29）官方测试套件 **204 项全绿**；后续 `develop` 增量补齐离线规则解析测试，独立分支 `feature-prediction` 另含 **35 项**预测规则与离线回放测试（该分支全量 **239 项通过**）。

---

## 八、团队分工与项目文档

### 团队成员

| 成员 | 分工职责 |
| --- | --- |
| **贾宇璠（组长）** | 公共架构与数据模型、AI 解析及离线规则引擎、触发协调器、AI 预测后端、三方审查集成与出包 |
| **罗鸿程** | ArkUI 页面与交互、编辑台与地点管理页、课表导入与作息校准、时间代理与系统通知适配 |
| **兰铮** | 定位权限与场景管理、GNSS 地理围栏、`FenceExtensionAbility` 跨进程投递链路 |

### 协作红线与关键文档
- 17 个公共模型、服务与端口契约文件纳入冻结清单管理，修改签名须团队同步并记录至语义决策台账。
- 详细设计与团队文档均归档于 `docs/` 目录：
  - [ContextCue 项目介绍](docs/ContextCue项目介绍.md)
  - [公共接口冻结清单](docs/team/公共接口清单-2026-10-21.md)
  - [语义决策台账](docs/team/语义决策台账-2026-11-28.md)
  - [AI 预测需求确认稿](docs/team/AI预测需求确认稿-2026-10-25.md)
  - [课程表功能说明](docs/team/课程表功能说明-2026-10-25.md)
  - [真实 AI 接入准备](docs/team/真实AI接入准备-2026-10-25.md)
  - [地理围栏生命周期说明](docs/location/geofence-lifecycle.md) / [围栏真机验证说明](docs/location/geofence-verification.md)
