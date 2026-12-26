# Changelog · 更新日志

To release: add a `## [x.y.z]` section at the top with a `### English` and a `### 中文` list, then push the `vx.y.z` tag. The section becomes the GitHub Release notes; the in-app update window shows the list in the user's language.

发布新版本时，在最上面加一节 `## [x.y.z]`，分别写 `### English` 和 `### 中文` 两个列表，再推送 `vx.y.z` 标签。这一节会成为 GitHub Release 说明，应用内更新窗口按用户语言显示对应列表。

## [1.4.8-personal]

### English

- Unlink any account: right-click its card and choose **Unlink Account…**. Tiny Usage stops reading it and deletes its own copy; the original account isn't changed.
- Settings now has two account rows. **Accounts** lists every linked account to edit or unlink; **Add account** offers each kind, with unlinked ones at the top to link again.
- Adding a Claude or Codex account shows the command to sign in with. A second Claude account gets its own config folder.
- Three or more accounts of one service are shown a page at a time. Swipe or drag sideways, or use the arrows and dots.
- Right-click a card to switch its service between **Tiled** and **Carousel**. In a carousel, the widget size sets one or two cards a page.
- Hold a card for a moment to pick it up, then drag it to a new place. Dragging at once no longer moves cards.
- The Antigravity switch is gone from Settings: add it to turn it on, unlink it to turn it off.

### 中文

- 所有账号都能取消关联：右键卡片选择 **取消关联…**，Tiny Usage 不再读取它，并删除自己保存的那一份，原账号不受影响。
- 设置中的账号收成两行：**已有账号** 列出全部账号，可编辑或取消关联；**添加账号** 按类别接入，取消关联过的排在最上面，点一下即可恢复。
- 添加 Claude 或 Codex 账号时会给出登录命令，第二个 Claude 账号使用单独的配置目录。
- 同一服务有三个或更多账号时分页显示，左右滑动、直接拖动，或点箭头和圆点翻页。
- 右键卡片可按服务切换 **平铺** 或 **轮播**；轮播时，组件大小决定一页放一张还是两张。
- 按住卡片片刻，浮起后再拖动即可换位，直接拖动不再误触换位。
- 设置中不再有 Antigravity 开关：添加即开启，取消关联即关闭。

## [1.4.7-personal]

### English

- Add several OpenAI-compatible APIs, each with its own name, from **Settings → OpenAI API** or the `+` beside the panel's API divider. Each card has its own refresh button.
- An update ends the Claude authorization, and the card now says so and asks you to authorize again. Reset credits read before stay on the card until they expire.
- **Settings → Reset credit reminder** notifies you a day before an unused reset credit expires. Off by default.
- Saved Codex accounts no longer lose their login when a renewal is slow or a proxy answers with an error page.
- After signing in again, a manual refresh works at once instead of waiting up to 30 minutes. Rate limits still apply.
- After the Mac wakes, Tiny Usage waits a minute for the network, and a first failed reading is retried within about two minutes. An API key that couldn't be reached is checked again after five.
- Antigravity is read in the background at most every 10 minutes, through `agy usage` where available. Being offline no longer hides it from the menu bar, and outdated answers after a reset are ignored.
- Claude Code's `/usage` gets more time on slow networks and also supplies per-model weekly limits.
- Codex's local logs are read past records that carry no quota, and an unreadable API settings file is backed up before a new one is saved.

### 中文

- 支持添加多个 OpenAI 兼容 API，可分别命名：在 **设置 → OpenAI API** 或面板 API 分隔线旁的 `+` 添加，每张卡片可单独刷新。
- 更新 App 后 Claude 授权会失效，现在卡片会明确提示重新授权；之前读到的重置卡会保留到各自的到期时间。
- 新增 **设置 → 重置卡到期提醒**：未使用的重置卡到期前一天发通知，默认关闭。
- 续期较慢或代理返回错误页时，已保存的 Codex 账号不再丢失登录。
- 重新登录后手动刷新立即生效，不用再等最多 30 分钟；限流仍会遵守。
- 睡眠唤醒后先等一分钟让网络恢复，首次读取失败约两分钟后重试；连不上的 API 密钥 5 分钟后重新检查。
- Antigravity 后台最快每 10 分钟读取一次，并优先使用 `agy usage`。断网时不再从菜单栏消失，重置后偶尔返回的旧额度会被忽略。
- Claude Code 的 `/usage` 在网络较慢时有更多等待时间，并能提供单个模型的每周额度。
- 读取 Codex 本地日志时会跳过不带额度的记录；API 配置文件损坏时，先备份再保存新配置。

## [1.4.6-personal]

### English

- Cards are now widgets you arrange yourself: a medium card takes the whole row, a small one half. Several accounts of one service (two Codex logins, two Antigravity accounts) start small and side by side; a single account fills its row.
- Right-click a card to change its size, move it earlier or later, or reset the layout, or drag it onto another card to take its place.
- **Settings → Panel layout** chooses Auto, One column or Two columns. Two columns widen the panel 1.6 times, and the two cards of a row share the taller one's height; a narrow panel always shows full-width cards.
- API keys have their own section under the accounts, and their cards fit half a row; a rejected key always gets the whole row.
- The Gemini card has an **API settings** link, like the OpenAI card.
- On a wide card, rows such as Command Code's remaining credits and valid-until date share one line.

### 中文

- 卡片改为可以自己排列的小组件：中组件占整行，小组件占半行。同一服务的多个账号（两个 Codex、两个 Antigravity）默认是小组件并排显示，单账号占整行。
- 右键卡片可切换大小、往前或往后移、恢复默认排列，也可以把卡片拖到另一张上占它的位置。
- **设置 → 面板布局** 可选自动、单列或双列。双列时面板加宽到 1.6 倍，同一行两张卡片取较高那张的高度；面板较窄时一律整行显示。
- API 密钥单独放在账号下方的分区，卡片也能放进半行；密钥失效时固定占整行。
- Gemini 卡片新增 **API 设置** 链接，与 OpenAI 卡片一致。
- 宽卡片里，Command Code 的剩余积分、有效期等行合并为一行显示。

## [1.4.5-personal]

### English

- Added an OpenAI API card for OpenAI or a compatible relay: enter a base URL and key in **Settings → OpenAI API** to see the balance, the models the key can call, and the current billing multiplier beside the balance (`≈` when estimated from today's or the latest day's charges).
- Dollar amounts show as `$12.50`, always with two decimals.
- The eye button now hides the API address together with account emails, in the panel and in the settings dialog.
- With several Codex accounts, the one signed in to the local Codex CLI shows a **Current account** badge and appears first.
- Codex accounts that CC Switch or a new `codex login` replaced keep their own cards, and their logins are renewed before they expire.
- A Command Code window that hasn't been used yet no longer shows a wrong reset time.

### 中文

- 新增 OpenAI API 卡片，支持 OpenAI 和兼容中转站：在 **设置 → OpenAI API** 填写地址和密钥，即可查看余额、可调用的模型，余额右侧显示当前计费倍率（按今日或最近一天扣费估算时标为 `≈`）。
- 美元金额统一显示为 `$12.50`，固定保留两位小数。
- 小眼睛按钮现在会同时隐藏账号邮箱和 API 地址，面板和设置弹窗都生效。
- 有多个 Codex 账号时，本机 Codex CLI 当前登录的账号会标为「当前账号」并排在最前。
- 被 CC Switch 或重新 `codex login` 替换掉的 Codex 账号会保留自己的卡片，登录过期前自动续期。
- Command Code 尚未使用的额度窗口不再显示错误的重置时间。

## [1.4.4-personal]

### English

- Added a Command Code card: 5-hour and weekly limits, the month's remaining credits and when the plan runs out. It reuses the key the Command Code CLI saved, or one you enter; reading usage spends no credits.
- Added a Gemini API key card: checks the key every 30 minutes by listing models (no tokens used), shows the models it can call, copies the key on click, and keeps a balance you note down yourself.
- Hidden account emails now keep the first letter and the `.com` ending (or the last character), so accounts stay tell-apart while sharing a screen.
- Keys entered for Gemini and Command Code are kept in Tiny Usage's data folder, readable only by your account, so updates no longer make them unreadable. Re-enter a Gemini key saved by 1.4.3-personal once.
- Pasting into the key dialogs works (⌘V no longer beeps), and hovering one Antigravity account in Settings no longer highlights both.

### 中文

- 新增 Command Code 卡片：显示 5 小时、每周额度、本月剩余积分和套餐有效期。复用 Command Code CLI 保存的密钥，也可以自己填写；读取用量不消耗积分。
- 新增 Gemini API 密钥卡片：每 30 分钟列出一次模型来检查密钥（不消耗 token），显示可调用的模型，点击即可复制密钥，还能记下自己填写的余额。
- 隐藏账号邮箱时保留首字母和 `.com` 结尾（没有 `.com` 时保留最后一位），共享屏幕时也能分清账号。
- Gemini 和 Command Code 手动填写的密钥改为保存在 Tiny Usage 数据文件夹里，只有你的账号能读取，更新后不会再读不到。1.4.3-personal 里保存过的 Gemini 密钥需要重新填写一次。
- 密钥输入框可以正常粘贴（⌘V 不再报错音）；设置里悬停一个 Antigravity 账号时，不会再两个一起高亮。

## [1.4.3-personal]

### English

- The main panel header now reads `AYue Usage` (app name, bundle and menu bar unchanged).

### 中文

- 主面板标题改为 `AYue Usage`（App 名称、安装包和菜单栏保持不变）。

## [1.4.1-personal]

### English

- Personal custom build based on `1.4.1`, published as a GitHub Pre-release with in-app auto-updates disabled so it stays separate from official releases and `appcast.xml`.
- Added dual Antigravity account tracking via isolated `agy` CLI profiles (supporting both `antigravity-oauth-token-unified` in agy 1.5.30+ and the legacy token file), with per-card manual refresh and plan display recorded on sign-in.
- Shows the account matching `agy login --status` first in the panel and Settings, keeps clean `Antigravity` card titles without `1`/`2` numbering, displays the app version at the bottom right of the main panel, and prevents the menu-bar Antigravity indicator from collapsing while re-checking the active account.

### 中文

- 基于 `1.4.1` 的个人自用版，以 GitHub Pre-release 发布且关闭应用内自动更新，与正式版、`appcast.xml` 和 Homebrew 正式 cask 完全隔离。
- 新增 Antigravity 双账号额度查看，通过隔离的 `agy` CLI 目录分别登录与查询（兼容 agy 1.5.30+ 的 `antigravity-oauth-token-unified` 与旧版凭据文件），支持卡片单独刷新并在登录时自动记录套餐名称。
- 卡片标题统一显示为 `Antigravity`（去掉 `1`/`2` 编号），带「agy 当前账号」标签的账号自动排在前面，主面板右下角固定显示版本号，并修复了点击菜单栏时 Antigravity 图标先收起再弹出的闪烁问题。

## [1.4.1]

### English

- Show each service’s account email directly beneath its header, with an eye button that masks or reveals all account emails together as `****` for screen sharing (also applied to unavailable banners and setup cards).
- Extract the signed-in email from `agy` CLI logs when Antigravity falls back to `agy -p /usage`, and preserve the previously captured plan name when the CLI reports the same email.

### 中文

- 在卡片标题下方直接展示账号邮箱，并新增全局同步的眼睛按钮一键遮罩或显示全部邮箱（`****`），方便录屏或截图隐私保护（同样作用于不可用提示条与引导卡片）。
- Antigravity 回退到 `agy -p /usage` 时从 CLI 日志识别当前登录邮箱，并在同一邮箱下保留此前从桌面端 RPC 获取到的套餐名称。

## [1.4.0]

### English

- Added Antigravity quota tracking (5-hour and weekly limits for both Gemini and Claude + GPT), with zero credential reads or Keychain prompts.
- Reads the running Antigravity app's local `language_server` RPC first, and falls back to `agy -p /usage --output-format json` in an isolated temporary directory when the app is closed (with auto-updates disabled and browser launchers blocked).
- Automatically enables Antigravity on first launch if Antigravity.app or `agy` is installed, and stays hidden otherwise; toggle it anytime in Settings or Show in menu bar.

### 中文

- 新增 Antigravity 配额支持（同时展示 Gemini 与 Claude + GPT 的 5 小时和每周额度），零凭证读取、零钥匙串弹窗。
- 优先通过运行中 Antigravity 桌面应用的本机 `language_server` RPC 获取配额；应用关闭时回退到隔离临时目录执行 `agy -p /usage --output-format json`（禁用自动更新并拦截浏览器弹窗）。
- 首次启动检测到已安装 Antigravity.app 或 `agy` 时自动启用，未安装则默认隐藏；可在设置及「在菜单栏显示」中随时开关。

## [1.3.0]

### English

- Fixed the app keeping a CPU core busy the whole time it ran, which made the Mac run hot. A menu-bar redraw was re-triggered by its own result, so the icon was redrawn continuously; it now redraws only when what it shows changes. Colors still follow the menu bar's own appearance.

### 中文

- 修复了 App 运行期间持续占满一个 CPU 核心、导致电脑发热的问题。菜单栏重绘会被自己的结果再次触发，图标因此不断重画；现在只在内容变化时重绘。配色仍会跟随菜单栏自身的外观变化。

## [1.2.0]

### English

- The menu bar icon no longer shows a hover tooltip that follows the cursor. Account details remain available to VoiceOver.

### 中文

- 菜单栏图标不再显示跟随鼠标的悬停提示框，账号详情仍可由 VoiceOver 朗读。

## [1.1.3]

### English

- Settings puts menu bar controls first and groups refresh options together.
- Service checkboxes line up on the right under Show in menu bar.

### 中文

- 设置优先显示菜单栏选项，刷新频率与手动刷新放在一起。
- 「在菜单栏显示」的服务复选框在右侧竖排对齐。

## [1.1.2]

### English

- Choose default, subtle, or custom menu bar colors. Subtle mode matches the menu bar icons when at least 50% remains. In custom mode, edit each quota color with a hex value or RGB sliders.

### 中文

- 菜单栏可选默认色彩、低调或自定义颜色。低调模式下，剩余配额达到 50% 时跟随菜单栏图标颜色。自定义模式可用十六进制色值或 RGB 滑块分别调整三档配额颜色。

## [1.1.1]

### English

- Choose which of Claude, Codex, and OpenCode Go appear in the menu bar. The panel still shows all services.
- Menu bar quota bars and percentages use a cool white when at least 50% remains. The panel still uses green for this range.

### 中文

- 可分别选择是否在菜单栏显示 Claude、Codex 和 OpenCode Go。面板仍显示所有服务。
- 剩余配额达到 50% 时，菜单栏的额度条和百分比显示冷白色。面板中这一档仍显示绿色。

## [1.1.0]

### English

- Connect OpenCode Go from Settings to see your 5-hour, weekly, and monthly quotas and reset times.
- See Claude Code quotas on first launch with your existing CLI login when fresh status-line data is unavailable.
- Keep Codex quota readings and session history tied to the same login directory, including custom `CODEX_HOME` folders.
- Switch between English, Simplified Chinese, and the system language in Settings.

### 中文

- 可在设置中接入 OpenCode Go，查看 5 小时、每周、月度配额及重置时间。
- 状态栏没有新数据时，可用已有的 Claude Code 登录查询配额，首次打开即可显示。
- Codex 配额与本地会话统一使用同一登录目录，支持自定义 `CODEX_HOME`。
- 可在设置中选择英文、简体中文或跟随系统。

## [1.0.0]

### English

- First public release: Claude and Codex quotas in the menu bar, with reset times and reset credits.
- Claude usage is read locally through Claude Code's status line; any status line you already have keeps working.
- In-app updates. The DMG is about 1 MB.
- English and Simplified Chinese.

### 中文

- 首个公开版本：在菜单栏显示 Claude 和 Codex 配额、重置时间与重置卡。
- 通过 Claude Code 状态栏在本地读取 Claude 用量，原有状态栏照常工作。
- 支持应用内自动更新，DMG 约 1 MB。
- 支持英文和简体中文。
