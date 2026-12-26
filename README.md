<p align="center">
  <img src="Assets/AppIcon.svg" width="112" height="112" alt="">
</p>

<h1 align="center">Tiny Usage</h1>

<p align="center"><sub>原生 macOS 应用 · Apple 芯片 · DMG 约 1 MB</sub></p>

<h3 align="center">不想动手，抬眼即知。</h3>

<p align="center">
  市面上的余额工具，几乎都要点开面板或手动刷新一次；<br>
  Tiny Usage 把 Claude、Codex、Antigravity、OpenCode Go 和 Command Code 的额度放进菜单栏，一眼就能看到。
</p>

<p align="center">
  <em>有些数字，挂在菜单栏才安心。<br>
  CPU 40%、RAM 76%、温度 56 °C。<br>
  嗯……那额度呢？</em>
</p>

<p align="center">
  <img src="docs/panel-202611271319.png" width="460" alt="Tiny Usage 详情面板显示 Claude、Codex 和 Antigravity 的剩余额度、重置倒计时和重置卡">
</p>

<p align="center">
  <a href="https://tiny-usage.ayue.dev">官网</a>
  · <strong><a href="#安装">安装</a></strong>
  · <a href="https://github.com/AhaYue/tiny-usage/issues">反馈</a>
  · <a href="README.en.md">English</a>
</p>

<p align="center">
  <a href="https://github.com/AhaYue/tiny-usage/releases/latest"><img src="https://img.shields.io/github/v/release/AhaYue/tiny-usage?style=flat&color=2563eb" alt="最新版本"></a>
  <a href="https://github.com/AhaYue/tiny-usage/actions/workflows/ci.yml?query=branch%3Amain+event%3Apush"><img src="https://img.shields.io/github/actions/workflow/status/AhaYue/tiny-usage/ci.yml?branch=main&amp;event=push&amp;label=BUILD" alt="构建状态"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-30363d?style=flat&logo=apple&logoColor=white" alt="macOS 14 或更高版本">
  <img src="https://img.shields.io/badge/Apple%20Silicon-30363d?style=flat" alt="Apple 芯片">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-30363d?style=flat" alt="MIT 许可"></a>
</p>

## 安装

需要搭载 Apple 芯片、运行 macOS 14 或更高版本的 Mac。

```sh
brew install --cask ahayue/tap/tiny-usage
```

也可以[下载 DMG](https://github.com/AhaYue/tiny-usage/releases/latest/download/TinyUsage.dmg)（约 1 MB），打开后将 **Tiny Usage** 拖入 **应用程序**。

### 首次启动

如果 macOS 拦截首次启动，前往 **系统设置 → 隐私与安全性 → 仍要打开**。

已登录的 Claude Code、Codex 和已安装的 Antigravity 可以直接使用（未安装时 Antigravity 默认隐藏，可手动添加）。已登录 Command Code CLI 时也会自动显示。OpenCode Go、Gemini API、OpenAI 或兼容中转站，以及更多 Claude、Codex 账号，都在 **设置 → 添加账号** 中选择类别接入。

## 功能

- **菜单栏**：额度可显示为进度条、百分比，或两者并排。
- **重置进度**：额度条上的竖线标记距离重置还有多久。
- **详情面板**：点开查看剩余百分比、重置倒计时和可用的重置卡。
- **重置卡提醒**：可在设置中开启，到期前一天发通知。
- **Antigravity 双账号**：在同一面板查看两个账号的额度，点卡片右上角单独刷新。
- **OpenAI API**：查看支持的模型、余额和计费倍率。
- **隐私**：点眼睛图标可同时隐藏账号邮箱和 API 地址。
- **小组件**：同一服务的多个账号并排各占半行，单账号占整行。右键卡片可调大小和顺序，也可以按住卡片片刻，浮起后拖动排序。
- **账号轮播**：同一服务有三个或更多账号时分页显示，左右滑动、直接拖动或点箭头翻页。右键卡片可按服务切换平铺或轮播。
- **账号管理**：在 **设置 → 已有账号** 中编辑或取消关联，也可以右键卡片操作。取消关联不影响原账号，之后可在 **添加账号** 中重新关联。
- **面板布局**：在设置中选择自动、单列或双列，双列时面板加宽。
- **服务显示**：选择哪些服务出现在菜单栏。
- **配色**：支持默认、低调或自定义配色。
- **语言**：支持简体中文、English，也可跟随系统。
- **更新**：自动检查，也可在设置中手动检查。

## 后续维护

Tiny Usage 就是图个省心。抬眼看看还剩多少额度、什么时候重置，就够了。维护范围也就到这儿，说到底就是个破工具。

API 卡片按需开启，仅在详情面板显示。

## 用量从哪里来

无需注册。配额由你的 Mac 直接向服务商查询，Tiny Usage 没有自建服务器，也不收集遥测数据。

<details>
<summary>服务接入与授权</summary>

- **Claude Code**：首次启动会自动接入并保留原有的 `statusLine`，备份配置，只采集额度百分比和重置时间。缺少新数据时，会尝试用已登录的 CLI 执行 `/usage`。在 **设置 → 关于 → Claude 状态栏 → 移除接入**可恢复原状，之后不会自动重新接入。
- **Claude 明细（可选）**：在 Claude 卡片授权使用 Claude Code 或 Claude 桌面应用的登录，可获取模型配额和重置卡。确认后才请求钥匙串权限，凭据只读。更新 App 后授权会失效，卡片会提示重新授权；在此之前，上次读到的重置卡会保留到各自的到期时间。
- **Codex**：使用已有的 CLI 登录查询配额，并读取同一 Codex 目录的本地会话记录，支持自定义 `CODEX_HOME`。显示多个 Codex 账号时，打开面板或刷新会核对本地主登录，将匹配的账号置顶并标为「当前账号」。
- **Antigravity** 默认通过桌面应用的本地服务或 `agy usage`（1.5.22 之前的版本用 `agy -p /usage`）显示 Gemini 与 Claude + GPT 的 5 小时和每周额度。后台最快每 10 分钟读取一次，手动刷新不受限制。
- **Antigravity 双账号（可选）** 需要 agy 1.5.28 或更高版本。添加前会检查独立登录目录，无需先登录终端。在 **设置 → 添加账号 → Antigravity（单独登录）** 分别登录两个账号，包括当前账号。添加后只显示已添加的账号。agy 将每份登录凭据单独保存在 Tiny Usage 数据目录下仅本人可访问的本地文件中。选择 **取消关联** 可删除对应的独立登录和缓存，两个都取消后不再显示 Antigravity。
- **当前账号** 由 `agy login --status` 确认。双账号模式下，菜单栏只显示匹配的账号，打开面板或手动刷新时重新检测。后台只刷新当前账号，面板顶部的刷新按钮可同时更新两个账号。当前账号排在前面，两张卡片独立执行 `agy usage --json`，不会切换终端登录。邮箱无法核实时丢弃结果，有缓存时标明上次更新时间。
- **OpenCode Go**：复用 `opencode-go` 的 API key，或填写套餐所在工作区的个人 key。手动填写的 key 存在钥匙串。支持 5 小时、每周和月度额度；点 **打开账单** 可查看工作区充值余额。
- **Command Code**：复用 `commandcode login` 保存的密钥，或填写自己的密钥。显示 5 小时、每周额度、本月剩余积分和套餐有效期，读取不消耗积分。
- **Gemini API**：填写一个 Google AI Studio 密钥，保存在 Tiny Usage 数据文件夹里，只有你的账号能读取。每 30 分钟列出一次模型来确认密钥可用，不消耗 token。Google 没有提供查询额度或余额的接口，所以卡片只显示是否可用和可调用的模型，余额可以自己填写一个数记在卡片上；点卡片即可复制密钥。
- **OpenAI API** 在 **设置 → 添加账号 → OpenAI API** 或面板 API 分隔线旁的 `+` 可添加一组或多组可信的 API 基础地址、密钥和可选名称，例如 `https://api.openai.com/v1` 或 `https://relay.example.com/v1`。密钥保存在仅本人可读的本地文件中，换地址需重新填写。每 30 分钟查询一次，也可单卡或全局手动刷新。点卡片顶部复制密钥。
- **余额** 支持部分中转站的 `credit_grants`、`subscription` + `usage`、New API、Sub2API、OpenRouter 和 DeepSeek 格式。密钥额度与账户余额分开显示，站点未提供换算信息时保留原始单位。OpenAI 官方普通密钥可点卡片链接前往[账单页](https://platform.openai.com/settings/organization/billing/overview)查看余额。
- **计费倍率** 显示在余额右侧。优先采用站点返回的倍率，否则按今日或最近有消费的一天的实际扣费与基础费用之比估算，标为 `≈`。没有可用数据时隐藏。点击模型数量可展开列表。

</details>

<details>
<summary>性能</summary>

关闭面板后释放视图，菜单栏每分钟重绘，睡眠时暂停。面板关闭时占用约 20 MiB 物理内存，空闲时平均占用单核 CPU 的 0.2%–0.3%（180 秒实测 0.22%）。见[性能实测](docs/PERFORMANCE.md)。

</details>

<details>
<summary>从源码构建</summary>

使用带 Swift 6 的 Xcode 工具链，在仓库根目录运行 `bash scripts/build-app.sh release`，生成 `dist/Tiny Usage.app`。

</details>

[MIT 许可](LICENSE) · 源自 [Mimir](https://github.com/erayendes/mimir) · [Sparkle](https://github.com/sparkle-project/Sparkle) 提供应用内更新 · 菜单栏设计参考 [ai-usage](https://github.com/wawaka/ai-usage)
