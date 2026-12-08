# 发热检查 App（iOS 自用版）

一个自己用的小工具：从 iPhone 内部数据反推「哪些程序在发热、各占多少」，并判断是不是有程序在偷偷跑。

**不测温度、不做标定实验**，全部基于系统内部已有的占用数据做估算。

---

## 一、整体链路（没有任何一步需要 Mac）

```
Windows 上写代码
      ↓  git push
GitHub Actions（云端 macOS 机器）自动编译
      ↓  产出未签名 IPA
Windows 下载 IPA
      ↓  Sideloadly 用你的 Apple ID 签名
装进 iPhone
```

关键点：**编译**这台 macOS 机器是 GitHub 免费提供的，**签名**用你自己的免费 Apple ID 在 Windows 上完成。

---

## 二、准备清单

| 东西 | 说明 |
|---|---|
| GitHub 账号 | 免费注册，Actions 用公开仓库**完全免费** |
| Windows 电脑 | 你已经有了 |
| 一台 iPhone | iOS 16 及以上 |
| 一根数据线 | 首次连接用，之后可以 Wi-Fi |
| iTunes（官网版） | **必须从 apple.com 下载，不要用 Microsoft Store 版**，否则连不上手机 |
| iCloud（官网版） | 同上，Sideloadly 依赖它 |
| Sideloadly | 从 sideloadly.io 下载，免费 |
| Apple ID | 用平时那个就行；想更安全可以注册个小号专门用来签名 |

> iTunes 和 iCloud 的官网版下载页：搜 "iTunes Windows 版 苹果官网"，认准 apple.com 域名。装之前先把 Microsoft Store 版卸载掉。

---

## 三、第一次跑通（约 40 分钟）

### 第 1 步：把代码传到 GitHub

1. 装 Git for Windows（如果还没装）；
2. 在 GitHub 网页上新建一个仓库，名字随便，**选 Public**（公开仓库的 macOS 构建额度免费）；
3. 在项目文件夹里打开 PowerShell，执行：

```powershell
cd "C:\Users\lu\Desktop\发热检查app"
git init
git add .
git commit -m "first build"
git branch -M main
git remote add origin https://github.com/你的用户名/你的仓库名.git
git push -u origin main
```

### 第 2 步：等云端编译

1. 打开 GitHub 仓库页面 → 顶部 **Actions** 标签；
2. 会看到一个叫 `Build Unsigned IPA` 的任务在跑；
3. 第一次大约 3–5 分钟；
4. 跑完后点进去，页面底部 **Artifacts** 里下载 `HeatCheck-unsigned-ipa.zip`，解压得到 `HeatCheck.ipa`。

如果失败了，点开红色那一步看日志，把错误贴给我。

### 第 3 步：装进手机

1. 数据线连接 iPhone，手机上弹「要信任此电脑吗」→ 点**信任**；
2. 打开 Sideloadly，左上角应该出现你的设备；
3. 把 `HeatCheck.ipa` 拖进 Sideloadly 的 IPA 框；
4. 在 Apple account 里填你的 Apple ID；
5. 点 **Start**，输入密码和双重认证验证码；
6. 进度条走完，桌面出现「发热检查」图标。

### 第 4 步：让它能打开（关键，漏了会闪退）

1. iPhone 上：**设置 → 通用 → VPN 与设备管理** → 点你的 Apple ID → **信任**；
2. iPhone 上：**设置 → 隐私与安全性 → 开发者模式** → 打开 → 重启手机；
3. 重启后点图标，会再确认一次，选「打开」。

---

## 四、7 天有效期怎么办

免费 Apple ID 签名的 App **7 天后会打不开**，这是苹果的规则，不是 bug。

三个办法：

1. **Sideloadly 自动续签**（推荐）：在 Sideloadly 里勾选自动刷新，它会有一个后台程序，只要你的电脑开着、并且和手机在同一个 Wi-Fi 下，就会在过期前自动重签；
2. **手动重签**：7 天到了，把同一个 IPA 再拖进 Sideloadly 装一次，数据不会丢；
3. **花钱省事**：Apple Developer Program 99 美元/年，签名有效期变成 1 年，也没有 3 个 App 的数量限制了。

其他限制：免费账号最多同时装 3 个自签 App，7 天内最多注册 10 个 App ID。

---

## 五、项目结构

```
发热检查app/
├── project.yml                      # 用 YAML 描述 Xcode 工程（不需要 Xcode）
├── .github/workflows/build-ipa.yml  # 云端编译脚本
├── Sources/
│   ├── App/
│   │   ├── HeatApp.swift            # 界面
│   │   └── MonitorEngine.swift      # 采样调度
│   ├── Sensors/
│   │   ├── ProcessSampler.swift     # 逐进程采样（核心）
│   │   └── SystemSampler.swift      # 整机信号
│   └── Engine/
│       └── AttributionEngine.swift  # 归因计算 + 偷跑检测
└── Resources/Info.plist
```

改完代码，`git commit` + `git push`，云端会自动重新编译，下载新 IPA 覆盖安装即可（数据保留）。

---

## 六、这一版能做什么

| 功能 | 状态 |
|---|---|
| 显示热状态等级 + 估算温度区间 | ✅ |
| 显示整机 CPU / 电量 / 亮度 / 网络 | ✅ |
| 逐进程 CPU 占用排行 | ⚠️ 取决于权限，见下 |
| 发热构成占比（应用 / 屏幕 / 充电 / 网络 / 系统） | ✅ |
| 偷跑检测（对比进程自身历史基线） | ✅ 基础版 |
| 数据持久化与历史时间线 | ❌ 待做 |

### 关于「逐进程排行」的权限风险

这是整个项目最不确定的一环。iOS 的沙盒可能会拦住读取其他 App 进程的调用。

App 启动后，卡片底部会显示一行探测结果，格式类似：

```
共扫描 312 个进程 · 枚举 312 个进程；可读他人 287/311
```

- **可读他人数量 > 0**：说明这条路通了，能看到完整的 App 排行；
- **可读他人 0**：说明被拦了，界面上会弹黄框提示，此时只能看到整机数据。

第一次装好后，请把这行文字告诉我，我据此决定下一步是加强进程分析，还是换方案。

---

## 七、常见问题

**Sideloadly 看不到手机**
先确认 iTunes 和 iCloud 是官网版。然后手机端「信任此电脑」，换一个 USB 口试试。

**报错 `AFC_E_MUX_ERROR` 或 `NP_E_CONN_FAILED`**
99% 是装了 Microsoft Store 版的 iTunes，卸载后装官网版。

**装完图标是灰的/点了闪退**
没做第四节的两个信任步骤。尤其是「开发者模式」，iOS 16 以后必须开。

**提示 `Maximum number of installed apps using a free developer profile`**
免费账号最多 3 个，删掉一个不用的自签 App。

**改代码后怎么更新**
push 后重新下载 IPA，用 Sideloadly 覆盖安装，本地数据会保留。

---

## 八、下一步

1. 先按上面跑通一遍，确认能装上、能打开；
2. 把界面底部那行「可读他人 x/y」的结果发我；
3. 根据结果决定：加强进程级分析，还是退到整机 + 手动标注的方案。

设计文档见同目录下的 `iPhone发热归因App_自用版实施方案_v2.md`。
