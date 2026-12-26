import SwiftUI

#if DEBUG
// Xcode: open the tiny-usage workspace, pick the TinyUsageCore scheme, open this file,
// and the canvas (⌥⌘↩) shows these. Same fixtures as `scripts/preview.sh`.
#Preview("面板 · 演示数据") { PreviewFixtures.panel(PreviewFixtures.store(), hideEmail: false) }
#Preview("面板 · 小组件") {
    PanelPreview(store: PreviewFixtures.allCards(), arrangement: PanelArrangement(), height: nil)
}
#Preview("面板 · 全部小组件") {
    PanelPreview(store: PreviewFixtures.allCards(), arrangement: PreviewFixtures.allSmall, height: nil)
}
#Preview("面板 · 单列") {
    PanelPreview(store: PreviewFixtures.allCards(), arrangement: PanelArrangement(), columns: .one, height: nil)
}
#Preview("面板 · Codex 三账号轮播") {
    PanelPreview(store: PreviewFixtures.threeCodexAccounts(), arrangement: PanelArrangement(), height: nil)
}
#Preview("面板 · Codex 三账号平铺") {
    PanelPreview(store: PreviewFixtures.threeCodexAccounts(), arrangement: PanelArrangement(layouts: ["Codex": .tiled]), height: nil)
}
#Preview("面板 · 授权已失效") { PanelPreview(store: PreviewFixtures.store(), authorizationLapsed: true) }
#Preview("面板 · 隐藏邮箱") { PreviewFixtures.panel(PreviewFixtures.store(), hideEmail: true) }
#Preview("面板 · 浅色") { PreviewFixtures.panel(PreviewFixtures.store(), hideEmail: false).preferredColorScheme(.light) }
#Preview("面板 · 首次使用") {
    PreviewFixtures.panel(PreviewFixtures.store([PreviewFixtures.emptyClaude]), capture: .waiting)
}
#Preview("设置") {
    ScrollView { PreviewFixtures.settingsFace() }
        .frame(width: PopoverMetrics.width, height: 620)
        .background(PopoverBackdrop())
}
#Preview("设置 · 菜单栏只显示 Codex") {
    ScrollView { PreviewFixtures.settingsFace(menuBarProviders: [.codex]) }
        .frame(width: PopoverMetrics.width, height: 620)
        .background(PopoverBackdrop())
}
#Preview("设置 · 已取消关联") {
    ScrollView { PreviewFixtures.settingsFace(unlinked: PreviewFixtures.unlinked) }
        .frame(width: PopoverMetrics.width, height: 620)
        .background(PopoverBackdrop())
}
#Preview("面板 · 全部取消关联") {
    PreviewFixtures.panel(UsageStore(services: [], unlinked: PreviewFixtures.unlinked))
}
#Preview("设置 · 正在登录 Antigravity") {
    ScrollView { PreviewFixtures.settingsFace(connecting: true) }
        .frame(width: PopoverMetrics.width, height: 620)
        .background(PopoverBackdrop())
}
#Preview("服务卡片") {
    VStack(spacing: 11) {
        ForEach(DemoData.services()) { ServiceCard(service: $0, now: Date()) }
    }
    .padding(11).frame(width: PopoverMetrics.width).background(PopoverBackdrop())
}
#Preview("关于") { AboutView(version: "预览").frame(width: 460, height: 560) }
#Preview("面板 · 缓存用量") {
    PreviewFixtures.panel(PreviewFixtures.store([PreviewFixtures.savedClaude()]), capture: .waiting)
}
#Preview("面板 · Antigravity") {
    PreviewFixtures.panel(PreviewFixtures.store(DemoData.services() + [PreviewFixtures.antigravity()]))
}
#Preview("Antigravity · 缓存用量") {
    PreviewFixtures.panel(PreviewFixtures.store([PreviewFixtures.antigravity(cached: true)]))
}
#Preview("Antigravity · 双账号") {
    PreviewFixtures.panel(PreviewFixtures.agyAccounts())
}
#Preview("Antigravity · 未核实账号") {
    PreviewFixtures.panel(PreviewFixtures.agyAccounts(unverified: true), hideEmail: true)
}
#Preview("面板 · OpenCode Go") {
    PreviewFixtures.panel(PreviewFixtures.store(DemoData.services() + [PreviewFixtures.openCodeGo()]))
}
#Preview("OpenCode Go · 缓存用量") {
    PreviewFixtures.panel(PreviewFixtures.store([PreviewFixtures.openCodeGo(cached: true)]))
}
#Preview("面板 · Command Code") {
    PreviewFixtures.panel(PreviewFixtures.store(DemoData.services() + [PreviewFixtures.commandCode()]))
}
#Preview("Command Code · 缓存用量") {
    PreviewFixtures.panel(PreviewFixtures.store([PreviewFixtures.commandCode(cached: true)]))
}
#Preview("Codex · 当前账号") { PreviewFixtures.panel(PreviewFixtures.codexAccounts(), hideEmail: false) }
#Preview("Codex · 隐藏邮箱与 API 地址") { PreviewFixtures.panel(PreviewFixtures.codexAccounts(), hideEmail: true) }
#Preview("OpenAI API · 多个 API") {
    PanelPreview(store: PreviewFixtures.openAIMultipleStore(), height: nil)
}
#Preview("OpenAI API · 中转站倍率") { PreviewFixtures.openAICard("openai-multiplier") }
#Preview("OpenAI API · 官方模型") { PreviewFixtures.openAICard("openai-official") }
#Preview("OpenAI API · 密钥额度") { PreviewFixtures.openAICard("openai-quota") }
#Preview("OpenAI API · 密钥无效") { PreviewFixtures.openAICard("openai-rejected") }
#Preview("OpenAI API · 无余额") { PreviewFixtures.openAICard("openai-unavailable") }
#Preview("面板 · Gemini API") { PreviewFixtures.panel(PreviewFixtures.geminiStore()) }
#Preview("Gemini API · 密钥无效") { PreviewFixtures.panel(PreviewFixtures.geminiStore(.rejected)) }
#Preview("Gemini API · 连不上") { PreviewFixtures.panel(PreviewFixtures.geminiStore(.unreachable)) }
#Preview("设置 · 自定义菜单栏配色") {
    ScrollView { PreviewFixtures.settingsFace(colorMode: .custom) }
        .frame(width: PopoverMetrics.width, height: 620)
        .background(PopoverBackdrop())
}
#endif
