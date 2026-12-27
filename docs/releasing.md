# 提交簿发布流程

在 Apple Silicon Mac 上发布。应用本身使用本地签名，Sparkle 对更新清单和 ZIP 另行签名。两者各自验证，均不代表 Apple 公证。

1. 在 `Support/Info.plist` 递增 `CFBundleShortVersionString` 和 `CFBundleVersion`。检查分支、变更范围、公开截图和 README。
2. 运行 `swift test` 和 `./scripts/package-update.sh`。脚本从钥匙串账户 `my.commit-bar` 核对更新公钥，生成并验证 `build/releases/v<版本号>/` 下的 ZIP、SHA-256 和 `appcast.xml`。维护者需沿用已发布版本对应的密钥。仅本地运行时改用 `./scripts/build-app.sh`，无需更新密钥。
3. 从正式提交创建同名 Git 标签。以草稿形式上传以上三个原始附件，核对摘要后设为最新稳定版。重新压缩会改变签名和摘要，已发布的版本应保留原附件。
4. 验证 [在线更新清单](https://github.com/erjin-zhi/commit-bar/releases/latest/download/appcast.xml) 和下载的 ZIP 与原件一致。分别用旧版与本版检查更新。打开应用并核实菜单栏、项目清单、固定和缩放状态。
5. [Homebrew Tap](https://github.com/erjin-zhi/homebrew-tap) 从已登记的 Cask 获取新版本和摘要。保持发布标签 `v<版本号>` 和文件名 `CommitBar-v<版本号>-macOS-arm64.zip`，发布后用 `brew fetch --cask erjin-zhi/tap/commit-bar` 核对。
