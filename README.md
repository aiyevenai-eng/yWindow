# yWindow

macOS 窗口排列工具，配合台前调度使用。菜单栏常驻。

- **⌃⌥⌘A**：按当前活动组窗口数自动排列（1 左半屏 / 2 左右分屏 / 3 三列 / 4 四宫格），带缓动，不弹确认
- **⌃⌥⌘Z**：撤销到排列前
- 只动当前对着的那块屏上的活动组；左边收纳组和其他显示器不碰

需要 macOS 14+ 和 Xcode Command Line Tools。

## 另一台电脑怎么装

```bash
git clone git@github.com:aiyevenai-eng/yWindow.git
cd yWindow
bash scripts/package-app.sh
ditto dist/yWindow.app /Applications/yWindow.app
bash scripts/sign-app.sh /Applications/yWindow.app
open /Applications/yWindow.app
```

第一次要到 **系统设置 → 隐私与安全性 → 辅助功能**，点 **+**，选 `/Applications/yWindow.app`，打开开关。以后在这台电脑上再编译，一般不用重新授权（用的是仓库里同一张本地签名证书）。

菜单栏出现 yWindow 图标后即可用快捷键。要点设置窗口：点图标里的「打开 yWindow」。

## 结构
- `Sources/yWindowApp` — 菜单栏 App
- `Sources/YWCore` / `Sources/YWSystem` — 布局与辅助功能写入
- `scripts/package-app.sh` — 编出 `dist/yWindow.app`
- `packaging/` — Info.plist 和本地签名证书
- `docs/` — 早期探针与阶段报告（开发记录）
