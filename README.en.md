<p align="center">
  <img src="Assets/AppIcon.svg" width="112" height="112" alt="">
</p>

<h1 align="center">Tiny Usage</h1>

<p align="center"><sub>Native macOS app · Apple Silicon · ~1 MB DMG</sub></p>

<h3 align="center">No need to lift a finger.</h3>

<p align="center">
  Most quota tools make you open a panel or hit refresh;<br>
  Tiny Usage puts Claude, Codex, Antigravity, OpenCode Go, and Command Code quotas in the menu bar — one glance is enough.
</p>

<p align="center">
  <em>Some numbers are reassuring to have in the menu bar.<br>
  CPU 40%, RAM 76%, temperature 56 °C.<br>
  Hmm… and quota?</em>
</p>

<p align="center">
  <img src="docs/panel-202611271319.png" width="460" alt="Tiny Usage details panel showing remaining Claude, Codex, and Antigravity quotas, reset countdowns, and reset credits">
</p>

<p align="center">
  <a href="https://tiny-usage.ayue.dev/en">Website</a>
  · <strong><a href="#install">Install</a></strong>
  · <a href="https://github.com/AhaYue/tiny-usage/issues">Feedback</a>
  · <a href="README.md">简体中文</a>
</p>

<p align="center">
  <a href="https://github.com/AhaYue/tiny-usage/releases/latest"><img src="https://img.shields.io/github/v/release/AhaYue/tiny-usage?style=flat&color=2563eb" alt="Latest release"></a>
  <a href="https://github.com/AhaYue/tiny-usage/actions/workflows/ci.yml?query=branch%3Amain+event%3Apush"><img src="https://img.shields.io/github/actions/workflow/status/AhaYue/tiny-usage/ci.yml?branch=main&amp;event=push&amp;label=BUILD" alt="Build status"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-30363d?style=flat&logo=apple&logoColor=white" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Apple%20Silicon-30363d?style=flat" alt="Apple Silicon">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-30363d?style=flat" alt="MIT License"></a>
</p>

## Install

Requires an Apple Silicon Mac running macOS 14 or later.

```sh
brew install --cask ahayue/tap/tiny-usage
```

Or [download the DMG](https://github.com/AhaYue/tiny-usage/releases/latest/download/TinyUsage.dmg) (about 1 MB), open it, and drag **Tiny Usage** to **Applications**.

### First launch

If macOS blocks the first launch, go to **System Settings → Privacy & Security → Open Anyway**.

Use your existing Claude Code and Codex logins. Antigravity turns on automatically if installed (otherwise you can add it yourself). Command Code also shows up on its own when its CLI is signed in. For OpenCode Go, the Gemini API, OpenAI or a compatible relay, and more Claude or Codex accounts, choose a kind under **Settings → Add account**.

## Features

- **Menu bar**: Show quota as bars, percentages, or both side by side.
- **Reset timing**: A tick on each quota bar shows how close it is to resetting.
- **Details panel**: Click for exact percentages, reset countdowns, and available reset credits.
- **Reset credit reminder**: Turn it on in Settings to be notified a day before one expires.
- **Two Antigravity accounts** appear together. Refresh either one from the top right of its card.
- **OpenAI API** shows supported models, balances and billing multipliers.
- **Privacy**: Click the eye to hide account emails and the API address together.
- **Widgets**: Several accounts of one service sit side by side, half a row each; a single account fills its row. Right-click a card to resize or move it, or hold it for a moment and drag it into place.
- **Carousel**: Three or more accounts of one service are shown a page at a time. Swipe or drag sideways, or use the arrows. Right-click a card to switch that service between tiled and carousel.
- **Accounts**: Edit or unlink accounts under **Settings → Accounts**, or by right-clicking a card. Unlinking doesn't change the original account, and **Add account** links it again.
- **Panel layout**: Choose Auto, one column or two columns in Settings. Two columns widen the panel.
- **Service visibility**: Choose which services appear in the menu bar.
- **Colors**: Choose default, subtle, or custom colors.
- **Language**: Use English, Simplified Chinese, or your system language.
- **Updates**: Automatic checks, with a manual check in Settings.

## What’s next

I built Tiny Usage for a little peace of mind. I can glance at the menu bar to see how much quota I have left and when it resets. That’s as far as I plan to take it. It’s just a scrappy little tool.

API cards are optional and appear only in the details panel.

## How Tiny Usage reads your quota

No sign-up required. Your Mac queries providers directly. Tiny Usage has no backend or telemetry.

<details>
<summary>Provider setup and authorization</summary>

- **Claude Code**: On first launch, Tiny Usage backs up your settings and connects to your existing `statusLine`. It keeps the original command running and saves only quota percentages and reset times. If data is stale, it can run `/usage` with your CLI login. Use **Settings → About → Claude status line → Disconnect** to restore the original status line and turn off automatic reconnection.
- **Claude details (optional)**: Authorize your Claude Code or Claude Desktop login from the Claude card to see model limits and reset credits. Tiny Usage requests Keychain access after you confirm and only reads the credentials. Updating the app ends the authorization, and the card then asks you to authorize again. Until you do, the reset credits read last stay until each one expires.
- **Codex**: Uses your CLI login to query quota and reads session history from the same Codex directory, including a custom `CODEX_HOME`. When multiple Codex accounts are visible, opening the panel or refreshing checks the main local login and puts the matching card first with a **Current account** badge.
- **Antigravity** shows 5-hour and weekly quotas for Gemini and Claude + GPT through the desktop app’s local service or `agy usage` by default (`agy -p /usage` before 1.5.22). Background reads are at least 10 minutes apart. Manual refreshes are not limited.
- **Two Antigravity accounts (optional)** require agy 1.5.28 or later. Tiny Usage checks the private login folder before sign-in, even when Terminal is signed out. Use **Settings → Add account → Antigravity (separate sign-in)** once for each account, including your current one. Only added accounts appear. agy saves each login in its own private local file inside the Tiny Usage data folder. **Unlink Account** removes that separate login and its cached usage. With both unlinked, Antigravity is no longer shown.
- **Current in agy** follows `agy login --status`. In this mode the menu bar shows only the matching account. Opening the panel or refreshing by hand checks again. Background refreshes update only the current account. The refresh button at the top of the panel updates both. The current account appears first, and each card runs `agy usage --json` independently without switching the terminal login. Unverified readings are discarded. Cached readings show their last update time.
- **OpenCode Go**: Reuse the `opencode-go` API key or enter a personal key for the subscription’s workspace. Manually entered keys are stored in Keychain. See 5-hour, weekly, and monthly limits, or click **Open billing** for the workspace credit balance.
- **Command Code**: Reuse the key `commandcode login` saved, or enter your own. See 5-hour and weekly limits, the month’s remaining credits, and when the plan period ends. Reading them spends no credits.
- **Gemini API**: Enter one Google AI Studio key, kept in Tiny Usage’s data folder and readable only by your account. Every 30 minutes Tiny Usage lists models to confirm the key works, which uses no tokens. Google offers no API for quota or balance, so the card shows only whether the key works and which models it can call, plus a balance you can note down yourself; click the card to copy the key.
- **OpenAI API** accepts one or more trusted base URLs, API keys and optional names under **Settings → Add account → OpenAI API** or via the `+` button on the panel's API divider, for example `https://api.openai.com/v1` or `https://relay.example.com/v1`. Keys are stored in a local file readable only by your account. Enter a key again when changing the address. Each card refreshes every 30 minutes or on demand. Click its header to copy the key.
- **Balance** supports common `credit_grants`, `subscription` + `usage`, New API, Sub2API, OpenRouter and DeepSeek formats. Key quotas are distinct from account balances. The card keeps raw units when the site supplies no conversion. With a regular OpenAI key, follow the link to the [billing page](https://platform.openai.com/settings/organization/billing/overview) for your balance.
- **Billing multiplier** appears beside the balance when available. If the site omits it, `≈` marks an estimate from actual charges divided by base cost for today or the most recent day with usage. Click the model count to expand the list.

</details>

<details>
<summary>Performance</summary>

Closing the panel releases its view. The menu bar redraws once a minute and pauses during sleep. With the panel closed it uses about 20 MiB of physical memory and averages 0.2–0.3% of one CPU core while idle (0.22% measured over 180 seconds). See the [measurement notes](docs/PERFORMANCE.md).

</details>

<details>
<summary>Build from source</summary>

With Xcode and Swift 6, run `bash scripts/build-app.sh release` from the repository root to create `dist/Tiny Usage.app`.

</details>

[MIT License](LICENSE) · Based on [Mimir](https://github.com/erayendes/mimir) · Updates by [Sparkle](https://github.com/sparkle-project/Sparkle) · Menu bar design inspired by [ai-usage](https://github.com/wawaka/ai-usage)
