<p align="center">
  <img src="docs/app-icon.png" width="104" height="104" alt="提交簿 CommitBar 应用图标">
</p>

<h1 align="center">提交簿 · CommitBar</h1>

<p align="center">
  <strong>每一次提交，都算数。</strong><br>
  <sub>在 Mac 菜单栏一起看本地、GitHub 和 GitLab 仓库的提交趋势。</sub>
</p>

<p align="center">
  <a href="https://github.com/erjin-zhi/commit-bar/releases/latest"><img src="https://img.shields.io/github/v/release/erjin-zhi/commit-bar?style=flat-square&amp;color=1677E8" alt="最新版本"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-24292F?style=flat-square&amp;logo=apple&amp;logoColor=white" alt="macOS 14 或更高版本">
  <img src="https://img.shields.io/badge/Apple_Silicon-555555?style=flat-square" alt="Apple Silicon">
</p>

<p align="center">
  <a href="https://github.com/erjin-zhi/commit-bar/releases/latest"><strong>下载最新版</strong></a> ·
  <a href="#安装">安装说明</a> ·
  <a href="#从今天的数字查到某次提交">使用指南</a> ·
  <a href="#用-token-连接账号">连接账号</a> ·
  <a href="#管理项目与清除缓存">项目管理</a> ·
  <a href="https://github.com/erjin-zhi/commit-bar/issues">反馈</a>
</p>

<p align="center">
  <img src="docs/comparison.png" width="46%" alt="三个示例仓库近 30 天的提交次数、同尺度趋势和合并提交墙">
  <img src="docs/overview.png" width="46%" alt="单仓库的 26 周提交墙、每日趋势、小时分布和最近提交">
</p>

## 安装

**Apple Silicon · macOS 14 或更高版本 · 需要 Git**

[下载最新版](https://github.com/erjin-zhi/commit-bar/releases/latest) 的 `macOS-arm64.zip`，解压后把「提交簿」拖进「应用程序」。打开后看菜单栏，应用没有 Dock 图标。发布包采用本地签名，尚未经过 Apple 公证，首次打开时 macOS 可能提示无法验证开发者。

也可以使用 [Homebrew Tap](https://github.com/erjin-zhi/homebrew-tap)。

```bash
brew tap erjin-zhi/tap
brew trust --cask erjin-zhi/tap/commit-bar  # Homebrew 7 及以上版本首次使用时执行
brew install --cask erjin-zhi/tap/commit-bar
```

## 从今天的数字查到某次提交

1. 打开菜单栏面板，用「＋」连接 GitHub 或 GitLab，按住 ⌘ 多选本地仓库文件夹，或手动填写 HTTPS、SSH 远程地址。
2. 点「对比」勾选仓库。每行展示今日次数、所选周期次数和同一刻度下的趋势。点一行进入该项目，点「概览」看所选仓库的合计。
3. 切换来源、分支、作者或日期范围。选择「只看我」会按 Git 配置中的邮箱匹配作者。
4. 在 26 周提交墙上点一天，或在时段图上点一个小时，查看对应记录。点短哈希复制完整提交 ID。
5. 看「记录」里每次提交右下角的分支标签。`main +2` 表示当前有三个分支包含该提交。点开查看完整分支名，选中一个即可筛选，之前选定的日期或小时也会保留。

| 想做什么 | 操作 |
| --- | --- |
| 切换项目 | 面板内按 ⌘1 至 ⌘9，按 ⌘0 返回对比。右键项目名可置顶 |
| 找出活跃分支 | 打开「分支」，点分支名再看每日趋势和提交记录 |
| 边工作边看 | 点右上角图钉固定面板，切换应用也能看。点菜单栏图标可暂时收起 |
| 调整面板 | 拖动任一底角改变宽高，拉高面板可在「概览」看到更多最近提交。双击底角恢复默认大小 |
| 调整外观 | 点调色板选主题色和菜单栏图标。macOS 26 起支持 Liquid Glass，动画跟随系统「减弱动态效果」设置 |

<details>
<summary>查看更多截图 · 批量刷新、缓存管理、多仓库对比与分支统计</summary>

<p align="center">
  <img src="docs/batch-refresh.png" width="46%" alt="同步 16 个远程仓库，显示已处理数量和正在同步的仓库数">
  <img src="docs/manage-projects.png" width="46%" alt="按 GitHub 来源筛选仓库，查看缓存总量及所选项目占用的空间">
</p>

<p align="center">
  <img src="docs/comparison-dark.png" width="46%" alt="近七天八个仓库的趋势对比">
  <img src="docs/branches.png" width="46%" alt="按分支查看可达提交数量">
</p>

</details>

截图取自使用示例数据的原生面板。项目列表、对比范围、窗口大小和图钉状态保存在本机。

## 用 Token 连接账号

从「＋」进入「连接 GitHub」或「连接 GitLab」。首次使用时，面板会直接显示这两个入口。点「创建 Token」打开所选平台的令牌设置，创建个人访问令牌后粘贴到提交簿的令牌输入框。

| 平台 | 只读权限和项目范围 |
| --- | --- |
| GitHub.com | 使用[细粒度个人访问令牌](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens)，授予 Metadata 和 Contents 只读权限。要覆盖所选个人或组织下的全部仓库，选 All repositories。组织可能需要审批。不同组织的令牌可用不同备注分别保存 |
| GitLab.com 和自建 GitLab | 使用带有 [`read_api` 和 `read_repository`](https://docs.gitlab.com/security/tokens/access_token_scopes/) 的个人访问令牌。自建服务先填实例的 HTTPS 根地址，例如 `https://git.example.com:8443/gitlab`，使用系统信任的证书，不加 `/api/v4` |

登录后，提交簿会自动读取所有分页。GitHub 列出令牌授权范围内的个人、组织和协作仓库，GitLab 列出当前账号作为成员参与的项目，包括子群组项目。可以搜索完整路径、多选或全选，搜索时「全选结果」只追加匹配项。点「添加并同步」才会按顺序下载所选项目的分支历史。停止后续同步会保留已添加的项目。再次打开账号即可读取最新列表，包括新建项目。

同一个 HTTPS 地址会沿用已有项目和快照。通过账号重新添加会切换到该账号，手动填写地址会切回本机 Git 凭据。令牌保存在本机钥匙串中。点账号右侧的「…」可以更新 Token 或退出登录，退出会移除本机保存的令牌，已有项目和快照仍可查看。登录账号不会更改 Git 的提交作者或「只看我」的邮箱。

批量导入或刷新时，同一账号连接的仓库共用一次钥匙串读取，批次结束后释放内存中的授权信息。取消授权后，本轮不再为该账号请求访问，其他账号继续同步。下次刷新会重新读取。不同账号和不同标签的 Token 分开保存，macOS 可能分别要求授权。

## 管理项目与清除缓存

在主面板或「添加项目」顶部点「管理项目」（窄窗口中显示「管理」）。点左上角「返回」、按 Esc 或 ⌘[ 可回到上一级。

- **按来源管理** 可选「全部」「本地」「远程」「GitHub」「GitLab」「其他」。远程包含所有平台，GitLab 包括通过账号导入的自建实例。无法识别平台的手动远程地址归入「其他」。本地仓库即使查看远程跟踪分支，也归入「本地」。
- **批量移除** 例如选「GitHub」后点「全选结果」→「移除项目」，核对名单后确认。可叠加名称或路径搜索。切换来源或修改搜索词会清空勾选，正在同步的项目不参与全选。
- **调整顺序** 点搜索框下方的「最早添加」可切换为最近添加、项目名称、缓存从大到小或置顶优先。排序保留勾选，不影响主面板。重新同步或重新关联已有项目不会改变它的添加顺序。

每行显示该项目的同步缓存在本机占用的磁盘空间。顶部「缓存总计」始终统计全部已添加项目，勾选后底部另显示所选项目的小计。同步、清除缓存或移除项目后会自动更新。本地项目直接读取原仓库，显示为 0 B。已移到废纸篓的缓存不计入总量。

- **移除项目** 从提交簿列表移除项目，同时把对应的远程缓存移到废纸篓。账号项目列表中「已添加」旁的垃圾桶可以直接移除单个项目。
- **清除缓存** 仅把所选远程项目的本机快照移到废纸篓，保留项目、账号和置顶状态，关闭这些项目的自动同步。以后点「同步此项目」或手动刷新包含它的范围时，会重新下载快照。

两种操作都会列出待处理的项目供确认，不会删除本地源码或远端仓库。正在同步的项目需等当前同步完成。右键项目标签或对比页中的项目行，也可以单独操作。

## 更新应用

点面板底部的版本号即可检查更新。默认每天自动检查一次，有新版时版本号旁的下载图标会高亮。右键版本号可以调整自动检查和自动下载，自动下载默认关闭。从 v1.0.0 起，提交簿使用 Sparkle 验证更新清单和安装包的签名。

## 从哪里读取

| 选择 | 记录来源 | 更新方式 |
| --- | --- | --- |
| 本地 | 本地分支，另含当前工作区的游离 HEAD | 打开时及每 30 秒检查所选范围，引用未变化时复用内存记录 |
| 远程跟踪 | 本地仓库里上次获取的远程跟踪分支 | 跟随外部 Git 工具的 fetch，提交簿只读，不会代为 fetch |
| 独立远程项目 | 远程地址对应的裸仓库，缓存放在 `~/Library/Application Support/CommitBar/Remotes/` | 添加时同步，以后点右上角刷新。项目菜单可单独开启「选中时每 5 分钟同步」，默认关闭 |
| 全部或已选项目 | 当前范围内各项目所选的来源 | 打开面板和定时检查只读取本地和已有快照。点右上角刷新会同步范围内的所有远程仓库，并重新统计本地项目 |

账号导入的项目通过 HTTPS 使用对应的 Token 同步。手动添加的远程项目使用系统 Git 已可用的凭据和 SSH 信任配置，请用无密码、无令牌的克隆地址。只获取分支历史，不检出工作树。服务器不支持对象过滤时可能下载完整对象。同步失败保留上次快照。

点右上角刷新时，单个项目只刷新自身。多仓库视图按点下刷新时「仓库」里选定的范围同步，搜索、作者和时间筛选只影响展示。最多同时同步 5 个远程仓库，已有快照会增量更新。进度条显示已处理数量和远程仓库总数。点「停止后续同步」会跳过排队的仓库，已开始的继续完成。个别失败不影响其余仓库，结束后显示同步时间、成功和失败数量，有跳过时也会列出数量。

切换已添加的项目时会保留时间范围和作者，重置分支。项目清单、对比范围、置顶、排序和时间范围保存在本机。连续切换时会复用最近 8 秒内读取的 Git 历史。若有不可用项目，面板标明部分统计，菜单栏隐藏数字。

## 数字怎么读

- 每个提交哈希计一次，包括合并提交。相同哈希跨分支、跨仓库只算一次。不同哈希的 cherry-pick 或 rebase 结果会分别计算。
- 分支页按各分支能追溯到的提交计数。选择某一分支后，概览、每日和记录只看该分支，分支页仍列出所有分支供比较。
- 记录里的分支来自当前所选来源，合并后同一次提交可能出现在多个分支。Git 提交本身不保存创建时所在的分支。多仓库视图中，展开标签可区分不同仓库中的同名分支。
- 按 Git 提交者时间和 Mac 本地时区归入自然日及 24 个小时。记录页只为非当年的日期显示年份。时间筛选含今天，支持近 7、30、90 天及全部时间。超过 90 天时趋势图展示最近 90 天，每日列表和时段统计覆盖完整选择范围。
- 今日与累计均跟随项目、来源、分支和作者。未提交的编辑、标签独有的历史和今天之后的日期不计。浅克隆只显示已有历史。
- 提交次数反映代码入库的频率。一次保存、一次 AI 对话和一次推送都可能对应零条或多条提交。

## 从源码运行

使用 Swift 6 和 macOS SDK，Swift Package Manager 会自动获取 Sparkle。

```bash
swift test
./scripts/build-app.sh
open build/提交簿.app
```

运行 `./scripts/build-app.sh --preview` 可在临时目录生成独立预览版，保留已有的打包文件。预览和正式打包共用本机的[签名配置](docs/releasing.md#固定本机签名)。未配置时使用临时签名（ad hoc），重新构建后 macOS 可能再次要求授权访问钥匙串。

[产品规划与统计口径](docs/plan.md) · [发布流程](docs/releasing.md)
