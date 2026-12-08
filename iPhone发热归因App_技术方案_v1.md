# iPhone 发热归因 App —— 技术方案与可行性评估（v1 讨论稿）

> 状态：待敲定稿。第 13 章列出需要你先拍板的 8 个决策点，其余章节可据此调整。

---

## 1. 核心结论（先看这三条）

**结论一：这个 App 不能做成"温度计"，必须做成"归因器"。**
iOS 从系统层面就不向第三方 App 开放 CPU、GPU、电池的温度读数。Apple 的开发者技术支持在 2026 年 9 月仍然明确回复："iOS SDK 没有任何获取 CPU 核心精确温度的 API。"公开可用的只有 `ProcessInfo.thermalState` 这一个四档枚举（nominal / fair / serious / critical）。任何在 App Store 上号称能显示"电池温度 xx℃"的 App，要么是估算，要么用了私有接口。

**结论二：做不了"测量"，但"归因"是可行的，而且有 20+ 个合法信号可用。**
热状态是"结果"，我们可以采集到足够多的"过程"信号——是否在充电、屏幕多亮、是不是 5G、信号好不好、有没有在通话、相机有没有被占用、设备是不是平放在床上、当前环境温度多少。用这些信号做概率归因，输出"充电 35% / 游戏 40% / 屏幕 15%"这类占比是完全可实现的，本质是一个多源证据融合问题，不是玄学。

**结论三：真正的技术分水岭不在算法，而在"自用"还是"上架"。**
- 自用（自签名 / TestFlight）：可以用私有接口读到真实电池温度，产品体验接近你最初想要的样子。
- 上架 App Store：只能拿到四档热状态，且必须放弃一切温度数值承诺。

这两条路的技术栈、开发量、风险完全不同，**这是第一个需要你决定的事**。

---

## 2. 命题修正：从"检测温度"到"归因发热"

### 2.1 为什么原命题在 iOS 上不成立

| 想拿的数据 | iOS 是否开放 | 说明 |
|---|---|---|
| CPU / GPU 核心温度 | 否 | Apple DTS 2026-09 明确回复无此 API |
| 电池温度（℃） | 否 | iOS 10 之后关闭了公开通道 |
| 机身 / 外壳温度 | 否 | 无对应传感器 API |
| 整机功耗（W） | 否 | 无 |
| 充电功率（W） | 否 | 只能看到电量百分比变化 |
| 其他 App 的 CPU 占用 | 否 | 沙盒隔离，无法枚举进程 |
| 系统进程负载 | 否 | 同上 |
| 蜂窝信号强度（dBm） | 否 | 只有制式（5G/LTE）和格数区间 |
| 环境温度 | 否 | 需自建（天气 API 近似） |
| **热状态等级** | **是** | `ProcessInfo.thermalState`，4 档 |
| **自身 App 的 CPU/GPU 时间** | **是** | MetricKit，24 小时聚合 |
| **电池电量 / 充电状态** | **是** | `UIDevice` |
| **屏幕亮度** | **是** | `UIScreen.main.brightness` |

IOKit 虽然在 iOS 16 起进入了 SDK，但 Apple 说明它"存在只是为了支持包含 DriverKit 扩展的 App，不能用来翻 I/O registry"。也就是说，网上那些 `IOKit` 读电池温度的代码，在正规 App 上是走不通的。

### 2.2 修正后的产品命题

> **不问"我的手机现在多少度"，而问"过去两小时，是什么让我的手机变热的，各占多少"。**

这个命题有三个好处：
1. 完全建立在合法可得的信号上；
2. 用户真正的痛点其实是"为什么烫、怎么解决"，而不是一个数字；
3. 归因结论可以直接驱动行动建议，产品闭环更强。

### 2.3 一个关键方法论：用"升温时间"替代"温度"

虽然测不到温度，但**热状态跃迁的时间是可精确测量的连续量**。

定义 **TTF（Time To Fair）** 与 **TTS（Time To Serious）**：从热状态为 nominal 开始，到首次进入 fair / serious 所经过的秒数。

在相同初始条件（室温、起始热状态、电量区间）下，TTF 越短，说明该场景的发热功率越大。这在统计上是一个严格的**生存分析（survival analysis）**问题，且天然处理"30 分钟内没升温"这类右删失样本。

**这个指标是整个方案的地基**：它把"我测不到温度"转化成了"我能测到发热速率"，而速率对归因来说比绝对温度更有用。

---

## 3. 平台能力边界（红黄绿灯）

### 🟢 绿灯：公开 API，无需特殊授权，上架无风险

- `ProcessInfo.thermalState` + `thermalStateDidChangeNotification`
- `ProcessInfo.isLowPowerModeEnabled`
- `UIDevice.batteryLevel` / `batteryState`
- `UIScreen.main.brightness`
- MetricKit 全套日报指标（见第 4 章）
- `CTTelephonyNetworkInfo`（当前制式）
- `NWPathMonitor`（WiFi / 蜂窝）
- `CXCallObserver`（是否在通话中）
- `AVAudioSession.isOtherAudioPlaying`（是否有其他 App 在放音频）
- `AVCaptureDevice.isInUseByAnotherApplication`（相机是否被占用，**待 PoC 验证**）
- ActivityKit（灵动岛实时播报）+ WidgetKit

### 🟡 黄灯：可用，但需用户授权或需向 Apple 申请

| 能力 | 门槛 | 风险 |
|---|---|---|
| 定位（用于天气 / 车载判断） | 用户授权 | 低 |
| 运动与健身（静止/步行/车载） | 用户授权 | 低 |
| 通知权限（发热提醒） | 用户授权 | 低 |
| 专注模式状态 `INFocusStatusCenter` | 用户授权 | 低 |
| Family Controls（看各 App 使用时长） | Apple 人工审核 + 用途必须是家长控制/数字健康 | **高** |
| FamilyActivityData（拿到真实 bundle id） | 同上，**且仅限欧盟地区设备** | **中国区不可用** |

### 🔴 红灯：明确不可用

- 任何温度数值（公开渠道）
- 其他 App 的 CPU / 内存 / 网络占用
- 系统进程列表
- 充电功率、信号强度 dBm
- 环境光传感器、气压以外的环境数据

### 关于 Family Controls 的重要说明

iOS 26.4 确实新增了 `FamilyActivityData`，可以拿到已安装 App 的真实 bundle identifier 和使用数据——这本来是"归因"最理想的数据源。但 Apple 的限制是：**只有位于欧盟境内、且登录欧盟区 Apple 账户的设备才能获得 `approvedWithDataAccess` 状态**，欧盟以外一律返回 `unavailable`。

同时，这个 entitlement 的用途必须是"家长控制 / 数字健康"，一个叫"发热检查"的 App 去申请，审核通过率不高。

**结论：中国大陆市场不要把这块当主路径，最多作为"进阶可选模块"。**

---

## 4. 数据源清单（23 项）

| # | 信号 | API | 粒度 | 权限 | 前台 | 后台 | 归因用途 |
|---|---|---|---|---|---|---|---|
| 1 | 热状态 | `ProcessInfo.thermalState` | 4 档 + 事件 | 无 | ✓ | ✓ | **结果变量 Y** |
| 2 | 低电量模式 | `isLowPowerModeEnabled` | 布尔 | 无 | ✓ | ✓ | 系统已在降频 |
| 3 | 电量 | `UIDevice.batteryLevel` | 1% | 无需 | ✓ | ✓ | 反推充电速率 |
| 4 | 充电状态 | `UIDevice.batteryState` | 4 态 | 无需 | ✓ | ✓ | **充电发热主证据** |
| 5 | 屏幕亮度 | `UIScreen.main.brightness` | 0–1 连续 | 无 | ✓ | ✗ | 屏幕发热 |
| 6 | 像素平均亮度 | MetricKit `PixelLuminanceMetric` | 日均 | 无 | 延迟 24h | — | OLED 功耗 |
| 7 | 自身 CPU 时间 | MetricKit `CPUTimeMetric` | 日均累计 | 无 | — | — | 自身能耗 |
| 8 | 自身 GPU 时间 | MetricKit `GPUTimeMetric` | 日均累计 | 无 | — | — | 自身能耗 |
| 9 | 前台时长 | `TotalForegroundTimeMetric` | 日均 | 无 | — | — | 使用强度 |
| 10 | 后台音频时长 | `TotalBackgroundAudioTimeMetric` | 日均 | 无 | — | — | 音频发热 |
| 11 | 后台定位时长 | `TotalBackgroundLocationTimeMetric` | 日均 | 无 | — | — | 定位发热 |
| 12 | 蜂窝信号分布 | `CellularConditionTimeMetric` | 直方图 | 无 | — | — | **弱信号发热** |
| 13 | 蜂窝制式 | `CTTelephonyNetworkInfo` | 5G/LTE/3G | 无 | ✓ | ✓ | 5G 高功耗 |
| 14 | 网络类型 | `NWPathMonitor` | WiFi/蜂窝 | 无 | ✓ | ✓ | 传输功耗 |
| 15 | 是否通话 | `CXCallObserver` | 布尔 | 无 | ✓ | ✓ | 语音/视频通话 |
| 16 | 相机被占用 | `AVCaptureDevice.isInUseByAnotherApplication` | 布尔 | 无 | ✓ | ✗ | 相机/录制（待验证） |
| 17 | 他 App 播放音频 | `AVAudioSession.isOtherAudioPlaying` | 布尔 | 无 | ✓ | ✓ | 视频/音乐 |
| 18 | 运动状态 | `CMMotionActivityManager` | 静止/走/跑/车载 | 授权 | ✓ | ✓ | 识别导航场景 |
| 19 | 设备姿态 | `CMMotionManager` | 重力向量 | 授权 | ✓ | ✓ | 平放/口袋 = 散热差 |
| 20 | 专注模式 | `INFocusStatusCenter` | 布尔 | 授权 | ✓ | ? | 使用情境 |
| 21 | 环境温度 | 天气 API + 定位 | 小时级 | 定位+联网 | ✓ | ✓ | 环境散热上限 |
| 22 | **电池温度** | 私有 IOKit / IOHIDEventSystemClient | 0.1 ℃ | **仅自签名** | ✓ | ✓ | 真实温度（自用专属） |
| 23 | 屏幕是否点亮 | `UIScreen.main.isCaptured` 等组合 | 近似 | — | ✓ | ✗ | 亮屏时长 |

第 22 项是"自用路线"能拿到、而"上架路线"永远拿不到的东西，也是两条路线体验差距的根本来源。

---

## 5. 发热原因分类体系

分类不是拍脑袋来的，直接对齐 Apple 官方支持文档里列出的"设备变热"场景，再补充工程经验：

| 编号 | 原因 | 典型场景 | 相对热功率基线（待标定） |
|---|---|---|---|
| C1 | 充电 | 有线快充 / MagSafe / Qi | 高（无线 > 有线） |
| C2 | 屏幕 | 高亮度 + 长亮屏 + 120Hz | 中高 |
| C3 | 游戏 / 3D 渲染 | 高帧率、光线追踪、AR | 高 |
| C4 | 相机 / 视频录制 | 长时间取景、4K 录制 | 高 |
| C5 | 视频播放 / 流媒体 | 高码率在线视频 | 中 |
| C6 | 蜂窝网络 | 5G、弱信号、个人热点 | 中高（弱信号时飙升） |
| C7 | 定位导航 | 车内导航、GPS 常开 | 中高 |
| C8 | 通话 | 语音 / 视频通话 | 中 |
| C9 | 后台同步 | iCloud 照片、备份、系统更新、Spotlight 索引 | 中（集中爆发） |
| C10 | 环境 | 阳光直射、高温、厚壳、被褥/枕头 | 高（散热受阻） |
| C11 | 电池老化 | 内阻升高，同等负载发热更多 | 低但持久 |
| C12 | 系统更新后短期 | 首次设置、恢复备份 | 中（1–2 天内自愈） |

C9 和 C12 是 Apple 官方文档特别点名的，很多人会误以为是手机坏了，识别出来很有价值。

---

## 6. 归因模型

### 6.1 总体思路

三层结构：**物理先验 → 证据似然 → 用户标注校准**。

不是"用机器学习猜"，而是"用物理学建模 + 用数据校准"，这样在样本量很少（个人只有一台手机）的情况下也能跑得动，而且每一步都可解释。

### 6.2 数学形式

设原因集合 \(C = \{c_1, \dots, c_n\}\)，观测证据 \(E = \{e_1, \dots, e_m\}\)。

每个原因有一个标定得到的先验热功率 \(w_i\)，每个证据对每个原因提供一个似然 \(L_j(e_j \mid c_i)\)。

后验占比：

\[
P(c_i \mid E) = \frac{w_i \prod_{j=1}^{m} L_j(e_j \mid c_i)}{\sum_{k=1}^{n} w_k \prod_{j=1}^{m} L_j(e_j \mid c_k)}
\]

工程上用对数域累加避免下溢：

\[
\log \tilde{P}_i = \log w_i + \sum_j \log L_j(e_j \mid c_i)
\]

再 softmax 归一化即得占比。

### 6.3 置信度

用后验分布的归一化熵衡量：

\[
\text{Conf} = 1 - \frac{H(P)}{\log n}, \quad H(P) = -\sum_i P_i \log P_i
\]

- 用户手动标注过的场景 → 置信度可到 0.8 以上；
- 纯推断、证据稀疏 → 0.4–0.6，**必须如实告诉用户"这是推测"**。

这一点很重要：产品诚实度决定口碑。宁可显示"我不确定"，也不要给一个假的精确数字。

### 6.4 一次演算（示例）

场景：22:10，MagSafe 无线充电，玩《王者荣耀》，屏幕亮度 78%，WiFi 连接，室温 26 ℃。

证据：`batteryState = charging`、`brightness = 0.78`、`thermalState: nominal → serious`（用时 11 分钟）、`NWPath = wifi`、用户标注"游戏"。

代入后典型输出：

| 原因 | 占比 | 依据 |
|---|---|---|
| C3 游戏 | 40% | 有用户标注 + 热状态快速跃迁 |
| C1 充电（无线） | 33% | 充电中，无线充电基线高 |
| C2 屏幕 | 16% | 亮度 0.78 偏高 |
| C10 环境 | 6% | 室温正常，扣减 |
| 其他 | 5% | — |

置信度 0.86（因为有用户标注）。

配套建议："试试拔掉无线充电再玩 10 分钟，如果仍然烫，说明主要热源是游戏而不是充电。"——**给用户一个可验证的实验**，这比任何百分比都更有说服力。

---

## 7. 标定实验设计（决定归因准不准的关键）

没有温度计，怎么知道权重 \(w_i\) 到底是多少？用 TTF/TTS。

### 7.1 实验矩阵

| 组 | 场景 | 控制变量 | 重复次数 |
|---|---|---|---|
| A | 待机（基线） | 飞行模式、屏幕熄灭 | 3 |
| B | 有线快充 20W | 电量 20%→80% | 3 |
| C | MagSafe 无线充 | 同上 | 3 |
| D | 游戏（固定一款、固定画质） | 亮度 50%、WiFi | 3 |
| E | 4K 录制 | 同上 | 3 |
| F | 在线视频 1080p | 同上 | 3 |
| G | 导航（车外/车内） | 屏幕常亮 | 3 |
| H | 5G vs LTE 下载同体积文件 | 弱信号/强信号各一组 | 3×2 |
| I | 语音通话 30 分钟 | 屏幕熄灭 | 3 |
| J | 充电 + 游戏叠加 | — | 3 |

### 7.2 记录方式

每组从 `thermalState == nominal` 且电量落在固定区间开始，每 30 秒记录一次全部信号，直到进入 serious 或满 30 分钟（删失）。

### 7.3 模型拟合

\[
\log T_{\text{serious}} = \beta_0 + \sum_i \beta_i x_i + \varepsilon
\]

\(x_i\) 为场景哑变量（充电、游戏、5G、亮度……），用 Cox 比例风险模型或稳健线性回归拟合。系数 \(\beta_i\) 的指数即"该因素使到达 serious 的时间缩短的倍数"，直接换算成先验权重 \(w_i\)。

**这一步做完，你的 App 就有了别人抄不走的东西：一台真机的实测发热系数表。**

### 7.4 成本

约 2–3 周，一台测试机，一个红外测温枪（可选，用于给 TTF 结果做交叉验证，几十元）。

---

## 8. 系统架构

```
┌─────────────────────────────────────────────┐
│  展示层  SwiftUI + Swift Charts              │
│  ├ 热状态时间线                              │
│  ├ 归因占比卡片                              │
│  ├ 建议引擎                                  │
│  └ Live Activity（灵动岛实时播报）            │
├─────────────────────────────────────────────┤
│  归因层  AttributionEngine                   │
│  ├ 规则引擎（硬约束，如"充电中"必进候选）      │
│  ├ 贝叶斯融合（第 6 章公式）                  │
│  └ Core ML 模型（可选，数据够了以后替代规则）  │
├─────────────────────────────────────────────┤
│  存储层  SwiftData                           │
│  ├ Sample（30s 采样）                        │
│  ├ ThermalEvent（跃迁事件）                  │
│  ├ Label（用户标注）                          │
│  └ MetricDaily（MetricKit 日报）              │
├─────────────────────────────────────────────┤
│  采集层  SensorHub                           │
│  ├ 前台：30s 轮询 + 通知监听                  │
│  ├ 后台：thermalState 通知（App 存活期间有效） │
│  ├ 定时：BGAppRefreshTask（约 30s，不保证）   │
│  └ 补采：BGProcessingTask（夜间，数分钟）     │
└─────────────────────────────────────────────┘
```

### 8.1 关于后台采集的真实约束

必须提前认清：iOS 没有"常驻后台"这回事。`BGAppRefreshTask` 单次约 30 秒、由系统决定什么时候给、可能整天都不给。所以：

- **不能承诺"7×24 连续监测"**；
- 现实策略是"前台高频 + 后台事件驱动 + 打开 App 时补算"；
- `thermalStateDidChangeNotification` 在 App 被挂起后不保证送达，只能在恢复时通过时间戳差补推。

这直接影响产品叙事：与其说"实时监测"，不如说"每次你觉得烫的时候打开它，它告诉你刚才发生了什么"。

### 8.2 实时播报模块（Live Activity）

用 ActivityKit 在灵动岛 / 锁屏常驻一个小卡片：

```
🌡 温热  ·  主要嫌疑：无线充电 33%  ·  已持续 12 分钟
```

支持的场景：用户主动开启"监测模式"后启动 Live Activity，持续 8 小时。这是"实时播报"在产品上的落点，也是差异化亮点（市面上几乎没有同类 App 做这个）。

---

## 9. 功能设计

### 9.1 MVP（第一版必须有）

1. **热状态时间线** —— 一天中什么时候烫、烫了多久，用颜色带呈现
2. **归因占比** —— 每次发热事件的 Top3 原因 + 占比 + 置信度
3. **一键标注** —— "刚才我在干什么"（游戏/视频/导航/通话/充电/没干嘛）
4. **建议引擎** —— 基于归因给出 1–3 条可执行建议
5. **发热日记** —— 历史记录，可回看"最近一周哪天最烫"

### 9.2 第二版

6. **实时播报**（Live Activity + 灵动岛）
7. **桌面小组件**：当前热状态 + 今日最高
8. **对比实验引导**："拔掉充电器再看 10 分钟"这类 A/B 提示
9. **电池健康趋势**（用充电曲线间接推断）

### 9.3 不建议做

- 精确温度数字（除非走自用私有 API 路线）
- 各 App 耗电排行（拿不到，且会误导）
- 社交 / 排行榜（与工具定位不符）

### 9.4 建议引擎的规则示例

| 归因结果 | 建议文案 |
|---|---|
| C1 充电 > 50% | "发热主要来自充电。无线充电效率约 75%，损耗全部变成热。试试换有线，或先暂停充电 15 分钟。" |
| C6 蜂窝 > 40% | "当前处于弱信号区，基带在加大发射功率。连个 WiFi 或开飞行模式能立刻降下来。" |
| C10 环境 > 30% | "室温 31℃，已经接近 iPhone 的设计上限 35℃。摘掉保护壳、别放在床上。" |
| C9 后台 > 30% | "疑似 iCloud 同步 / 照片分析在跑。插电放一晚，明天会自己好。" |

---

## 10. 三条技术路线对比

| 维度 | 路线 A：纯公开 API（上架） | 路线 B：自签名（自用） | 路线 C：企业签名 / TestFlight |
|---|---|---|---|
| 能否读真实温度 | 否 | **能**（私有 IOKit） | 否（上架审核口径） |
| 能否上 App Store | 能 | 不能 | TestFlight 可（90 天一期） |
| 有效期 | 永久 | 免费账号 7 天重签 / 付费 1 年 | TestFlight 90 天 |
| 设备数 | 无限 | 免费 3 台 / 付费 100 台 | 10000 |
| 开发量 | 中 | 中 + 私有接口适配 | 中 |
| 主要风险 | 归因准确度说服力弱 | 每 7 天重签、iOS 升级可能失效 | 审核 |
| 适合谁 | 想做成产品 | **只想解决自己的问题** | 小范围分享 |

**建议：如果目标只是"搞明白我的手机为什么烫"，走路线 B；如果目标是"做一个能给别人用的 App"，走路线 A，并把路线 B 的私有能力做成"开发者模式"隐藏开关（自签版可用、上架版编译剔除）。**

---

## 11. 风险清单

| # | 风险 | 等级 | 应对 |
|---|---|---|---|
| R1 | 归因结果无法被"真值"验证 | 高 | 用 TTF 代理 + 红外测温枪交叉验证 + 用户标注做准监督 |
| R2 | 后台采集被系统掐断，数据断档 | 高 | 产品叙事改为"事件驱动"，不承诺连续监测 |
| R3 | 上架被拒（2.5.1 私有 API / 2.5.4 后台滥用） | 中 | 上架版编译期剔除私有接口；后台只用官方 BGTask |
| R4 | 用户误以为"这是温度计"，产生信任落差 | 中 | UI 上明确标注"推测"和置信度，不显示伪精确数字 |
| R5 | 中国区 FamilyControls 数据不可用 | 确定 | 不作为主路径 |
| R6 | 电芯温度 ≠ 外壳体感温度 | 中 | 说明"体感滞后于电芯"；用外壳测温做校准 |
| R7 | 隐私合规（位置、健康、使用习惯） | 中 | 全本地存储、不上传、可一键导出/删除 |
| R8 | 单一机型标定，换机后系数失效 | 中 | 系数按机型分组，首次使用时做 3 分钟快速校准 |

---

## 12. 开发排期（单人估算）

| 阶段 | 内容 | 工期 |
|---|---|---|
| P0 | 可行性 PoC：验证 `isInUseByAnotherApplication`、`CXCallObserver`、后台通知送达率 | 1 周 |
| P1 | 采集层 + 本地存储 + 热状态时间线 | 2 周 |
| P2 | 标定实验（第 7 章）+ 权重表 | 2–3 周 |
| P3 | 归因引擎 + 占比 UI + 置信度 | 2 周 |
| P4 | 建议引擎 + 发热日记 + 标注 | 1.5 周 |
| P5 | Live Activity + 小组件 | 1 周 |
| P6 | 打磨、上架（或自签分发） | 1 周 |
| **合计** | | **约 10–11 周** |

如果只做路线 B 的自用最小版（采集 + 温度曲线 + 手动标注），**3 周可出可用版本**。

---

## 13. 待敲定决策点（需要你拍板）

1. **产品目标**：只给自己用（路线 B），还是要做成能分享/上架的 App（路线 A）？
2. **能否接受"没有精确温度数字"** 这个前提？如果不能，只能走自签名 + 私有接口。
3. **目标机型与最低 iOS 版本**？（决定能否用 ActivityKit、SwiftData、iOS 26.4 新 API）
4. **是否愿意做第 7 章的标定实验**？（2–3 周，决定归因是"真准"还是"看起来准"）
5. **是否接受"打开 App 时才分析"的交互模型**？（不承诺常驻后台）
6. **技术栈**：纯原生 SwiftUI，还是用 React Native / Flutter 降低门槛？（原生在传感器访问上优势明显）
7. **是否需要后端**？（建议第一版全本地，零服务器成本）
8. **时间预算**：是当课程项目（要交文档和答辩），还是长期个人工具？

---

## 附录 A：关键 API 代码骨架

```swift
// 热状态监听
NotificationCenter.default.addObserver(
    forName: ProcessInfo.thermalStateDidChangeNotification,
    object: nil, queue: .main
) { _ in
    let state = ProcessInfo.processInfo.thermalState
    let event = ThermalEvent(timestamp: .now, state: state)
    store.append(event)
}

// 电池状态
UIDevice.current.isBatteryMonitoringEnabled = true
let level = UIDevice.current.batteryLevel      // 0.0 – 1.0
let state = UIDevice.current.batteryState      // .charging / .unplugged / .full

// 屏幕亮度
let brightness = UIScreen.main.brightness      // 0.0 – 1.0

// 通话检测
let callObserver = CXCallObserver()
callObserver.setDelegate(self, queue: nil)
// 回调中 call.isOutgoing / call.hasConnected 判断通话中

// MetricKit 订阅
MXMetricManager.shared.add(self)
func didReceive(_ payloads: [MXMetricPayload]) {
    for p in payloads {
        // p.cpuMetrics?.cumulativeCPUTime
        // p.gpuMetrics?.cumulativeGPUTime
        // p.displayMetrics?.averagePixelLuminance
        // p.cellularConditionMetrics?.histogrammedSignalStrength
        // p.locationActivityMetrics
    }
}
```

## 附录 B：术语

| 术语 | 含义 |
|---|---|
| thermalState | iOS 系统热状态，四档：nominal / fair / serious / critical |
| TTF / TTS | 从 nominal 到 fair / serious 的耗时，本方案用作发热速率的代理指标 |
| MetricKit | Apple 官方性能与电量指标框架，每天最多回传一次过去 24 小时数据 |
| Live Activity | 灵动岛 / 锁屏常驻活动卡片，ActivityKit 提供 |

---

*本文档为讨论稿，第 13 章的决策确定后再出 v2。*
