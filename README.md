# pasteit

原生 macOS 剪贴板管理器，参照 [Paste](https://pasteapp.io) 的核心功能和界面实现，去掉了 MCP / AI、订阅和 iCloud 同步。没有任何付费墙，所有功能直接可用。

菜单栏常驻，按 ⇧⌘V 在屏幕底部唤出一条横栏，浏览、搜索并粘贴你复制过的任何内容。

## 界面

横栏横贯屏幕底部，分两层：

- **顶部一行**：搜索、各个列表的标签（剪贴板历史、Paste Stack，以及你创建的每个 Pinboard，带彩色圆点），右侧是筛选和“…”菜单。
- **下面一行卡片**：每条记录是一张方形卡片。卡片顶部的彩条取自来源应用图标的颜色，显示类型、时间，右侧是应用图标；中间是内容预览；底部是字数、图片尺寸或文件大小，以及 ⌘N 快捷键提示。

鼠标悬停在卡片顶部的彩条上可以看到来源应用和完整的复制时间。

## 功能

- **自动记录剪贴板历史**：文本、富文本（保留 RTF / HTML 格式）、链接、图片、文件、颜色。重复复制同一条内容会把它移到最前面，不会产生重复项。
- **搜索与筛选**：按内容或来源应用搜索，按类型 / 应用 / 日期筛选，完整的键盘导航，⌘ 点按多选。
- **两种粘贴方式**：直接粘贴到当前应用，或只复制到剪贴板由你手动粘贴；也可以按纯文本粘贴。
- **Pinboard**：把常用条目固定成板块，清空历史也不会丢。
- **Paste Stack**：按顺序堆叠多条内容，依次粘贴，支持全部粘贴和反转顺序。
- **条目操作**（右键卡片）：编辑文本、复制、以纯文本粘贴、固定、加入 Stack、打开、快速查看、在 Finder 中显示、分享、复制 HEX。
- **暂停 / 恢复**：可以定时（5 / 15 / 30 分钟、1 小时）或直到手动恢复，在“…”菜单里。
- **隐私**：忽略指定应用；跳过密码管理器标记为机密的内容；跳过应用产生的临时内容；密码输入框获得焦点（安全输入）时不记录文本。
- 简体中文 / 英文，跟随系统语言。

## 下载安装

到 [Releases](https://github.com/changediff/pasteit/releases) 下载 `pasteit-<版本>-macos-universal.zip`，解压后把 `pasteit.app` 拖进「应用程序」文件夹。运行环境是 macOS 13 或更新。这是通用构建，Intel 和 Apple Silicon 的 Mac 都原生运行；不过 Apple Silicon 上还没有实际运行过，见发布说明里的「验证情况」。

应用没有经过 Apple 公证，第一次直接双击会被系统拦下。在应用上点右键选「打开」，或者到 系统设置 › 隐私与安全性 里点「仍要打开」。打开后按「首次使用」授权。

想自己构建看下一节。

## 构建

需要 Swift 6 工具链，运行环境为 macOS 13 或更新。装了 Xcode 的机器直接可用；只有命令行工具和 swift.org 工具链的机器也可以，配置方法见 [HANDOFF.md](HANDOFF.md) 第 2 节。

```bash
./scripts/build-app.sh                # 产物在 build/pasteit.app，只含本机架构
./scripts/build-app.sh --universal    # Intel 和 Apple Silicon 通用
swift test --disable-xctest            # 单元测试（Swift Testing）
```

单元测试用的是 Swift Testing。装了 Xcode 的机器上 `swift test` 也可以；`--disable-xctest` 是给没有 XCTest 的机器用的（命令行工具和 swift.org 工具链都不带它）。

发布用的压缩包和校验和由 `./scripts/package-release.sh` 生成（`build/release/`），发布说明在 [RELEASE_NOTES.md](RELEASE_NOTES.md)，`./scripts/publish-release.sh` 负责传到 GitHub。

安装：把 `build/pasteit.app` 拖到「应用程序」文件夹，然后打开它。

运行一次 `./scripts/create-signing-identity.sh` 会生成一个本地自签名证书（放在项目的 `.signing/` 里），之后构建都用它签名。脚本最后要把这张证书设为「受信任的代码签名证书」，`codesign` 才肯用它：默认做法对所有用户生效，需要输入一次 sudo 密码；加 `--user-trust` 则只对当前用户生效，由系统弹窗要密码。没有这张证书时构建只能用 ad-hoc 签名，而 ad-hoc 签名每次构建都不一样，系统会因此忘记「辅助功能」授权，直接粘贴随之失效。

接手开发请先读 [HANDOFF.md](HANDOFF.md)：项目现状、还没做完的事、调试方法和踩过的坑都在那里。

## 首次使用

1. 第一次复制时，系统会询问是否允许 pasteit 访问其他应用的剪贴板，选择允许。
2. 默认的「直接粘贴到当前应用」需要辅助功能权限：系统设置 › 隐私与安全性 › 辅助功能。设置窗口的「粘贴」标签页里有直达按钮和授权状态。没有这项权限时，pasteit 在每次启动和每次粘贴时都会说明，不会默默失败。
3. 如果 ⇧⌘V 已被别的程序注册，启动时会提示。退出占用它的程序，或到 设置 › 快捷键 换一个组合键。
4. 有的程序不注册快捷键，而是自己监听按键（Paste 就是这样）。它们不影响 pasteit 注册，但会在 ⇧⌘V 按下时一起跳出来抢键盘焦点，粘贴和关闭面板之后焦点也留在它们那里。pasteit 会先把焦点取回来再粘贴，并在第一次遇到时提示；最好还是退出那个程序，或者给其中一个换快捷键。

## 快捷键

全局快捷键（都可以在设置里修改，需要包含 ⌘ 或 ⌃ 并且至少两个修饰键）：

| 快捷键 | 作用 |
| --- | --- |
| ⇧⌘V | 呼出横栏 |
| ⌃⌘V | 快速粘贴最近一条，不打开横栏 |
| ⌃⌥⌘V | 呼出 Paste Stack |

横栏内：

| 按键 | 作用 |
| --- | --- |
| ← → | 在一行卡片中移动选择，按住 ⇧ 扩展多选（↑ ↓ 等同于 ← →） |
| ⌘1 … ⌘9 | 直接粘贴第 N 张卡片 |
| ⏎ | 粘贴选中的卡片（在 Stack 中会同时把卡片出栈） |
| ⇧⏎ / ⌘C | 复制到剪贴板 |
| ⌘⏎ / ⇧⌘V | 以纯文本粘贴 |
| 空格 | 快速查看 |
| ⌘O | 打开 |
| ⌫ | 删除 |
| ⌘A / ⌘ 点按 | 多选 |
| ⌘N | 新建文本 |
| ⌘F / 直接打字 | 搜索 |
| ⌥⌘← / ⌥⌘→ | 切换历史、Stack 和各个 Pinboard |
| ⌘, | 设置 |
| Esc | 搜索框里有内容时先清空搜索；编辑时先取消编辑；否则关闭横栏 |
| ⌘Q | 退出 pasteit |

## 数据

保存在 `~/Library/Application Support/pasteit/`（`clipboard.sqlite` 和 `Attachments/`），不会上传到任何地方。

默认保留 1 年、最多 2000 条，都可以在设置里调整；已固定的条目和 Paste Stack 里的条目不受限制。数据库损坏时会自动把原文件移到 `backup-<时间戳>/` 并重建。

### 从 ClipDeck 升级

pasteit 原来叫 ClipDeck。改名之后系统把它当成另一个应用（Bundle ID 从 `com.clipdeck.mac` 变成 `com.pasteit.mac`），旧的东西不会自动带过来：

- **辅助功能权限**要重新打开一次；需要授权「读取其他应用的剪贴板」的系统上，那个授权也要重新给。
- **快捷键等设置**恢复为默认。想沿用旧的，在 pasteit 没有运行时执行：`defaults export com.clipdeck.mac - | defaults import com.pasteit.mac -`
- **历史记录**还在原来的位置。先退出 ClipDeck 和 pasteit，再把 `~/Library/Application Support/ClipDeck/` 改名为 `pasteit`。数据库格式没有变。

## 调试

用临时数据把各个界面抓成图片后退出，用来检查 UI：

```bash
build/pasteit.app/Contents/MacOS/pasteit --ui-snapshot out.png --data-dir /tmp/pasteit-demo \
  --ui-snapshot-state history   # history | stack | pinboard | search | multi | editor | prompt
                                # | focussearch | far
                                # | settings-general | settings-shortcuts | settings-paste | settings-privacy
                                # | alert-accessibility | alert-accessibility-clipboard | alert-focusconflict
  --ui-appearance light         # 或 dark
  --ui-snapshot-hold 8          # 关闭前停留的秒数，便于在外部检查窗口位置
```

图片是窗口服务器合成后的画面，毛玻璃效果也在里面；窗口不在屏幕上时退回直接绘制视图，那样没有毛玻璃，系统按钮的文字也可能画错，看到可疑的地方先别急着修。`alert-…` 三个状态把弹窗按出现时的样子显示出来，不等待按钮。要用打包后的 app 里的可执行文件：`swift build` 的裸产物里没有本地化字符串，界面显示的是文案的键。

`--data-dir` 和 `--defaults-suite` 可以把数据和偏好设置隔离出来，方便测试。带了 `--defaults-suite` 时设置窗口不再记住位置：那是 AppKit 写进标准偏好域的，不受这个参数约束。

不用鼠标键盘检查整条链路的脚本在 `scripts/e2e/`，都要先解锁屏幕：

```bash
./scripts/e2e/capture.sh                     # 启动后复制五种内容，逐个检查是否入库
./scripts/e2e/startup-alert.sh               # 没有辅助功能权限时，启动要有提示
./scripts/e2e/paste-probe.sh paste-shortcut  # 直接粘贴的完整流程，见下
```

检查「直接粘贴」的完整流程——面板关闭、键盘焦点回到目标应用、⌘V 送达。需要 pasteit 已有辅助功能权限，并先建好探针（`scripts/paste-probe/`，一个带 Edit 菜单的文本框小应用）：

```bash
./scripts/paste-probe/build.sh
./scripts/e2e/paste-probe.sh paste-shortcut
```

脚本跑的是 `--paste-probe` 模式：3 秒后打开面板，再过 1.5 秒粘贴最新一条。参数有八个：`paste` 和 `paste-shortcut` 是粘贴，`-shortcut` 后缀用真实的快捷键打开面板（其它监听这个快捷键的程序也会被唤醒）；`-dismiss` 后缀像 Esc 那样关闭面板，用来检查关闭之后焦点有没有回来；把开头的 `paste` 换成 `copy` 则是「只复制到剪贴板」。脚本最后给出一行 `RESULT: PASS`，或者 `RESULT: FAIL` 加原因，判据是探针的日志、剪贴板和 pasteit 自己的日志。它只往探针应用里粘贴，历史记录放在临时目录。`copy` 和 `copy-dismiss` 不需要辅助功能权限，其余六个需要。每一步都写在日志里：

```bash
log stream --level debug --predicate 'subsystem == "com.pasteit.mac"'
```

## 与 Paste 的差异

没有包含：iCloud 同步与共享 Pinboard（需要 Apple 开发者账号和 iCloud 容器）、MCP / AI 相关功能、订阅与授权、链接预览联网抓取、图片文字识别、「快捷指令」集成。

## 已知限制

- 只有运行过 `create-signing-identity.sh`，签名才是固定的；否则是 ad-hoc 签名，每次重新构建后都要重新勾选辅助功能权限。
- 另一个工具也在响应同一个快捷键时，每次粘贴和关闭面板都会多一次很短的激活切换（菜单栏闪一下；全屏应用会被切出再切回）。
- 应用不在沙盒中运行，因为读取其他应用复制的内容需要这样。
