# ClipDeck 交接文档

最后更新：2026-12-26。描述的代码状态是提交 `aad9a3a`，之后的提交只改了文档。

> 开发要从原来的 Mac 转到另一台电脑上继续。这份文档写给下一个接手的人：项目现在是什么样、哪件事没做完、之前踩过哪些坑。面向使用者的说明在 [README.md](README.md)，两份文档的内容不重复。
>
> 原电脑上 agent 的记忆和临时调试文件都不在仓库里，其中有用的结论已经全部写进本文。

## 1. 现状

- **功能已完成。** [README](README.md)「功能」一节列出的内容都已实现，`swift test` 的 81 个用例全部通过（2026-12-26，macOS 27.3.1 / Xcode 27.3 / Swift 6.4.4）。
- **最近一轮工作是修复「直接粘贴到当前应用」失效。** 修复代码已全部提交，单元测试通过，但最终版**没有做过实机验证**，也**没有安装到任何一台电脑上**。接手后的第一件事是把它验证并装上，见第 5 节。
- 除此之外没有已知的未完成功能。最初的设计计划不在仓库里，功能范围以 README 为准。

## 2. 在新电脑上开始

需要 Xcode（Swift 6 或更新），运行环境是 macOS 14 或更新。没有第三方依赖。

```bash
git clone git@github.com:changediff/pasteit.git && cd pasteit
swift test                              # 81 个用例应全部通过
brew install openssl                    # 下一步需要 OpenSSL；系统自带的是 LibreSSL，不支持
./scripts/create-signing-identity.sh    # 生成本机的代码签名身份，每台电脑一次，原因见第 4 节
./scripts/build-app.sh                  # → build/ClipDeck.app
```

安装就是把 `build/ClipDeck.app` 放进 `/Applications`：拖进「应用程序」文件夹，或者先退出正在运行的 ClipDeck 再用 `ditto` 拷贝。

首次运行要在系统弹窗或系统设置里手动授权两项：读取其他应用的剪贴板（第一次复制时弹出）、辅助功能（直接粘贴必需）。

想带上旧电脑的数据：在 ClipDeck 没有运行时，把 `~/Library/Application Support/ClipDeck/` 整个目录拷到新电脑的同一位置。这次修复没有改动数据库结构，旧数据可以直接用。

### 哪些东西不在 git 里

| 路径 | 说明 |
| --- | --- |
| `.signing/` | 本机的签名身份（独立钥匙串和随机密码）。被 `.gitignore` 排除，不需要也不能迁移，在新电脑上重新生成。 |
| `build/`、`.build/` | 构建产物。 |
| `Resources/AppIcon.icns` | 被忽略，但 `build-app.sh` 发现它不存在时会用 `scripts/make-icon.swift` 生成。 |
| 推送凭据 | 不在仓库里。新电脑按自己的 GitHub 账号配置 SSH 或 HTTPS 之后才能推送。 |

## 3. 代码结构

Swift Package，三个 target：

- **`ClipDeckCore`**（库）：不涉及界面的核心逻辑。单元测试只测这一层。
- **`ClipDeck`**（可执行文件）：应用层。SwiftUI 画界面，AppKit 管窗口和事件。
- **`ClipDeckTests`**：81 个用例。

| 文件 | 内容 |
| --- | --- |
| `Sources/ClipDeckCore/Model/` | `ClipItem`（一条记录）、`ClipKind`（文本、富文本、链接、图片、文件、颜色）、`Pinboard`、`ClipDraft`、`ClipQuery`、`AppSettings`（偏好设置，存在 `UserDefaults`） |
| `Sources/ClipDeckCore/Storage/` | `SQLiteDatabase`（`import SQLite3` 的薄封装）、`ClipStore`（建表、增删改查、搜索、Pinboard、Paste Stack、保留期清理） |
| `Sources/ClipDeckCore/Clipboard/` | `PasteboardReader` / `PasteboardWriter`、`ClipboardMonitor`（每 0.5 秒轮询一次 `changeCount`）、`ClipboardCapturePipeline`（后台解析和入库）、`ClipboardPrivacyPolicy`、`PasteSequence`（直接粘贴的时序决策） |
| `Sources/ClipDeckCore/Hotkey/` | `KeyboardShortcut`、`HotKeyCenter`（Carbon `RegisterEventHotKey`） |
| `Sources/ClipDeck/ClipDeckApp.swift` | 入口、`AppDelegate`、`--ui-snapshot` 用的示例数据 |
| `Sources/ClipDeck/AppController.swift` | 中枢：剪贴板采集、面板开关、快捷键注册、粘贴分发、暂停与保留期、菜单栏图标（`StatusItemController`）、所有调试用的启动参数 |
| `Sources/ClipDeck/Panel/` | `PanelController`（非激活的 `NSPanel` 和键盘处理）、`PanelModel`（面板的状态和操作）、`PanelView` / `PanelComponents`（SwiftUI 界面） |
| `Sources/ClipDeck/SettingsUI/` | 设置窗口、快捷键录制控件 |
| `Sources/ClipDeck/Support/Helpers.swift` | `DirectPaste` 和 `FocusReturn`（见第 6 节），以及应用图标和缩略图缓存、音效、Quick Look、登录启动 |
| `Resources/` | `Info.plist`（`LSUIElement`，Bundle ID 是 `com.clipdeck.mac`，日志的 subsystem 也是它）、`zh-Hans.lproj` 和 `en.lproj` |
| `scripts/` | `build-app.sh`（构建、组装 `.app`、签名）、`create-signing-identity.sh`、`make-icon.swift`、`paste-probe/`（粘贴流程的测试靶子） |

几个值得先知道的设计点：

- **面板只借键盘焦点，不激活 ClipDeck。** 它是一个 `.nonactivatingPanel`，浮在屏幕底部。这样关掉之后原应用不会被切换走，直接粘贴的难点全部来自这个机制（第 6 节）。
- **面板里的按键全在一个地方处理。** `PanelController.handleKey` 用 `NSEvent.addLocalMonitorForEvents` 接住所有按键，在 SwiftUI 和响应链看到之前就处理掉，不依赖哪个视图是第一响应者。
- **数据库没有版本号。** 建表用 `CREATE TABLE IF NOT EXISTS`，加列靠 `ClipStore.addColumnIfMissing`（查 `PRAGMA table_info`，缺了就 `ALTER TABLE`）。改表结构时照这个方式兼容旧数据库，并补测试。
- **两种语言的文案必须和源码一致。** `Localizable.strings` 里的键要和源码用到的完全一样，不能多也不能少，占位符也要对应。`LocalizationTests` 会检查。

调试用的启动参数（都在 `AppController.init(arguments:)` 和 `start()` 里解析）：

| 参数 | 作用 |
| --- | --- |
| `--data-dir <目录>` | 数据库和附件放到指定目录，不碰用户的数据 |
| `--defaults-suite <名字>` | 用独立的偏好域 |
| `--ui-snapshot <图片>` | 用示例数据把界面渲染成图片后退出。配合 `--ui-snapshot-state`、`--ui-appearance`、`--ui-snapshot-hold`，用法见 README「调试」 |
| `--paste-probe`、`--paste-probe-shortcut`、`--paste-probe-dismiss` | 实测直接粘贴的完整流程，见第 7 节 |

## 4. 签名和辅助功能权限

直接粘贴靠 `CGEvent` 模拟 ⌘V，这需要「辅助功能」权限。macOS 按签名身份记住这项授权，身份一变，权限就没了。

- **ad-hoc 签名每次构建的身份都不一样。** 重新构建一次，系统就忘记一次授权，直接粘贴随之悄悄失效。这是之前「粘贴失效」的原因之一。
- **`scripts/create-signing-identity.sh` 生成一份固定的本地身份。** 它在 `.signing/` 里建一把自签名证书（CN 是 `ClipDeck Local Signing`），放在独立的钥匙串里，随机密码存在 `.signing/password`。证书不进登录钥匙串，也不进钥匙串搜索列表。删掉 `.signing/` 就能撤销。
- **`scripts/build-app.sh` 发现这份身份就用它签名**，否则退回 ad-hoc。两种情况下都会跑 `codesign --verify --strict`。
- **换了签名身份之后要重新授权一次。** 系统设置的辅助功能列表里会多出一条 ClipDeck，把它的开关打开，旧的那条可以删掉。ClipDeck 发现自己没有权限时会弹窗说明，并提供直达按钮。

还没验证的、有问题的：

- **「签名固定之后授权能跨构建保留」是设计意图，没有实机验证过。** 新电脑上授权后重新构建一次，看权限是否还在。
- **脚本对 openssl 的检查不够。** 它只检查 `openssl` 命令存不存在，但它用到的 `pkcs12 -legacy` 系统自带的 LibreSSL 3.3.6 并不支持，需要 Homebrew 的 OpenSSL（原电脑上用的是 OpenSSL 4.1.1）。只有 LibreSSL 时，脚本会在中途失败，而不是在开头给出清楚的提示。可以顺手改进。

## 5. 验证状态

已经确认的：

- `swift test` 的 81 个用例通过。其中 `PasteSequenceTests` 覆盖了「什么时候可以发 ⌘V」和「焦点不在目标应用时怎么办」的全部决策分支。
- `./scripts/build-app.sh` 能用固定签名身份产出 `build/ClipDeck.app`，`codesign --verify --strict` 通过。

**没有确认的，接手后请先做：**

1. **最终版代码的实机验证。** 修复过程中在中间版本上用探针（第 7 节）实测通过的场景：
   - 没有别的工具抢焦点时粘贴，⌘V 在开始粘贴后约 21 毫秒送达；
   - Paste 同时响应 ⇧⌘V 时粘贴，ClipDeck 发现键盘焦点被留在别处，做了一次很短的激活切换，⌘V 约 76 毫秒后送达；
   - 上面两种情况下按 Esc 关闭面板，键盘焦点都回到了原来的应用；
   - 快速粘贴（⌃⌘V）等到按键松开之后才发 ⌘V。

   之后又改了两处，改完时屏幕处于锁定状态，没能再测：按键状态改读 HID（`CGEventSource` 的 `.hidSystemState`）；探针模式的前置检查挪到第 3 秒。源码最后一次改动是 2026-12-14 23:18，晚于原电脑 `build/` 里的产物，所以那个产物也不代表最终代码。
2. **固定签名身份签出来的应用没有安装过**（见第 4 节）。原电脑上装的是 2026-11-30 的 ad-hoc 版本，不含这次修复。
3. **两个新弹窗没有检查过界面**，实测时顺手看一眼文案和按钮：没有辅助功能权限时的提示（启动时和粘贴失败时都会出现）、发现焦点冲突时的提示（只出现一次）。

## 6. 「直接粘贴」是怎么工作的，之前为什么失效

用户在面板里选中一条记录、粘贴方式是「直接粘贴到当前应用」时，流程是这样的：

1. `AppController.deliver(_:plainText:paste:into:)` 把内容写进剪贴板，然后调用 `PanelController.hideImmediately()` 让面板立刻下屏，不走收起动画。
2. `DirectPaste.paste(into:panelHasReleasedFocus:)` 每 10 毫秒问一次 `PasteSequence.nextStep`，直到三件事同时成立：
   - 面板已经下屏，而且不再是 key window（`PanelController.hasReleasedFocus`）；
   - 目标应用在最前面，不是的话最多每 0.2 秒激活它一次；
   - 触发这次粘贴的按键已经松开，最多等 0.5 秒。

   从开始算起超过 1.5 秒还不行就放弃，内容留在剪贴板里，并写一条错误日志。
3. `FocusReturn.returnFocus(to:)` 确认目标应用**真的持有键盘焦点**之后，才发出 ⌘V（`DirectPaste.postKey`，把 `CGEvent` 投递到 `cghidEventTap`）。
4. 如果第 3 步发现键盘焦点在别的应用那里，`FocusReturn` 会短暂地真正激活 ClipDeck 再退出来，让系统把焦点交还给目标应用。这次粘贴完成 0.6 秒后，提示用户一次「有别的程序也在响应这个快捷键」。

按 Esc 关闭面板时也走第 3、4 步，只是不发 ⌘V。快速粘贴（⌃⌘V）不打开面板，目标是此刻最前面的应用。

失效的原因和对应的修法：

| 原因 | 修法 |
| --- | --- |
| 面板收起有动画。⌘V 在面板还是 key window 的时候就发出了，被面板自己吃掉 | 粘贴时用 `hideImmediately()` 直接下屏，并等 `hasReleasedFocus` 为真才继续 |
| 别的剪贴板工具（Paste）不注册 ⇧⌘V，而是自己监听按键。按下快捷键时它和 ClipDeck 都会跳出来抢键盘焦点；ClipDeck 的面板关闭时，系统把焦点交还给**上一个**抢焦点的程序，也就是 Paste，⌘V 于是打进了 Paste | `FocusReturn` 通过辅助功能 API（`kAXFocusedApplicationAttribute`）查当前持有键盘焦点的进程，不是目标就做一次真实的激活切换把焦点要回来。`FocusHandoff` 决定什么时候切、多久放弃 |
| 快速粘贴 ⌃⌘V 触发的时候 V 键还按着。对一个已经按下的键再发一次 keyDown 会被系统丢弃 | 发 ⌘V 之前等 V、⌃、⌥、⇧ 松开，最多等 0.5 秒。读的是 HID 的物理按键状态，模拟出来的按键不算在内 |
| ad-hoc 签名每次构建都变，辅助功能权限被系统忘记。应用只在第一次提示过一次，之后就静默失败 | 用固定的签名身份（第 4 节）。没有权限时每次启动、每次粘贴都弹窗说明，并提供「只复制到剪贴板」的切换 |

相关代码：

- `Sources/ClipDeckCore/Clipboard/PasteSequence.swift`：`PasteSequence`（什么时候可以发 ⌘V）和 `FocusHandoff`（焦点不在目标应用时怎么办）。都是纯逻辑，所有时间常量都在这个文件里，有单元测试。
- `Sources/ClipDeck/Support/Helpers.swift`：`FocusReturn`（查焦点、把焦点要回来）、`DirectPaste`（轮询、发按键）、`PasteTarget`。
- `Sources/ClipDeck/AppController.swift`：`deliver`、`closePanel`、`quickPaste`、`promptForAccessibility(itemIsOnClipboard:)`、`presentFocusConflictHintIfNeeded`。
- `Sources/ClipDeck/Panel/PanelController.swift`：`hide(completion:)`、`hideImmediately()`、`hasReleasedFocus`。
- 文案：`Resources/*/Localizable.strings` 里的 `alert.accessibility.*` 和 `alert.focusConflict.*`。

## 7. 调试

### 看日志

```bash
log stream --level debug --predicate 'subsystem == "com.clipdeck.mac"'
```

类别有四个：`panel`（面板开关和焦点变化）、`focus`（焦点交还）、`paste`（粘贴时序）、`app`。

- 在 zsh 里 `log` 是内建命令，查历史日志要用 `/usr/bin/log show`。
- 查 WindowServer 的焦点分配记录时，用**绝对时间窗口**（`--start`、`--end`），不要用「最近 N 秒」。后者会把用户当时正在输入的内容相关的记录一起打出来：

  ```bash
  /usr/bin/log show --start "2026-12-14 22:19:00" --end "2026-12-14 22:20:00" \
    --predicate 'process == "WindowServer" AND eventMessage CONTAINS "destinations for Keyboard"'
  ```

- `Logger` 里插值的动态字符串要写 `privacy: .public`，否则在日志里显示成 `<private>`。

### 实测完整流程（探针）

`scripts/paste-probe/` 是一个带 Edit 菜单的文本框小应用。ClipDeck 的 `--paste-probe` 模式会像用户操作一样走一遍粘贴流程，探针把收到的 ⌘V 和「粘贴了 N 个字符」写进自己的日志。日志里不记录内容本身，因为用户在这个窗口前输入的任何东西都会进到那里。

```bash
# 先退出正在运行的 ClipDeck，否则它也会响应真实的快捷键
./scripts/paste-probe/build.sh
open -n build/PasteProbe.app --args --log /tmp/paste-probe.log --copy probe --life 30
open -n build/ClipDeck.app --args --paste-probe --paste-probe-shortcut
grep -E "⌘V|pasted" /tmp/paste-probe.log      # 两行都出现才算通过
```

- `--paste-probe`：第 3 秒打开面板，第 4.5 秒粘贴最新一条，第 7 秒退出。历史记录放在临时目录，不碰用户的数据。
- `--paste-probe-shortcut`：用真实的 ⇧⌘V 打开面板，所以也会唤醒其它监听这个快捷键的程序。Paste 在运行时，这就是「冲突场景」。不加这个参数就直接打开面板。
- `--paste-probe-dismiss`：像 Esc 那样关闭面板，不粘贴。用来检查「关闭面板之后焦点有没有回来」。
- 第 3 秒时如果最前面的应用不是探针，ClipDeck 会直接退出，什么都不粘贴。屏幕锁定时应用没法激活，也会走到这里，所以要先解锁。
- 用 `open -n` 启动 ClipDeck，不要直接运行 `Contents/MacOS/ClipDeck`。直接运行时，辅助功能的授权记在终端（或 agent）头上，测不出装好的应用到底有没有权限。
- 探针必须用 `open` 启动，这样才能可靠地到最前面。

要测的场景：干净粘贴、冲突粘贴、干净关闭、冲突关闭（后两个加 `--paste-probe-dismiss`）、授权之后重新构建看权限是否还在。快速粘贴 ⌃⌘V 没有自动化的办法，要手动按一下。

### 调试时注意

- 不要按 bundle id 去查找或启动 ClipDeck。有些自动化工具会因此直接启动 `/Applications` 里安装的那一份，用的是用户的真实数据。要启动就带上 `--data-dir`。
- 测试用的实例用完要退出：它会注册全局快捷键，还会把剪贴板内容记进数据库。

## 8. 约束

这些规矩项目一直遵守，请继续保持：

- **不要动用户的真实数据**：`~/Library/Application Support/ClipDeck/` 和 `~/Library/Preferences/com.clipdeck.mac.plist`。测试和调试一律用 `--data-dir`、`--defaults-suite` 隔离，单元测试用内存里的 `UserDefaults`。`--paste-probe` 默认就用临时目录。
- **不要退出或改动用户正在运行的 Paste。** 它和 ClipDeck 用同一个快捷键，这是已知的冲突，第 6 节的办法就是为它准备的。
- **改了源码之后，重新构建并更新 `/Applications/ClipDeck.app`**，先确认它没在运行。
- **改表结构要兼容已有的数据库**，并补测试。

## 9. 实现上踩过的坑

这些都是调试了一轮才弄明白的，在同样的工具链上（Xcode 27 / macOS 27）还会遇到。

面板和 SwiftUI：

- 面板里一个存在但隐藏的 `TextField`（宽度为 0、透明度为 0）会在面板变成 key window 时立刻成为第一响应者，调用 `makeFirstResponder(nil)` 也拦不住。有效的做法：闲置时让它留在视图层级里但 `.disabled(true)`；要聚焦时分两步，先置一个「请求聚焦」的标志让它启用，再在下一轮 run loop 里设置 `@FocusState`。只在需要时才插入这个输入框，或者在它还是 disabled 的时候聚焦，都拿不到焦点。这个 SDK 里没有 `allowsWindowKeyboardFocus`。
- 面板的按键不要用一连串 `.onKeyPress` / `.onMoveCommand` 来处理。这个 SDK 里它们的签名和常见的写法不一样，修饰键一多类型检查器就放弃。统一在本地事件监视器里处理（见 `PanelController.handleKey`）。焦点落到位之后，要把用户刚按下的那个键用 `panel.sendEvent` 重新投递一次，输入法才能看到它。
- `ScrollViewReader.scrollTo(id)` 不带 anchor 时只滚动到刚好露出目标的那一点，正适合方向键在一行卡片里移动。
- 用 `cacheDisplay` 渲染出来的界面会缺少未选中的标签页标题和毛玻璃效果。这是截图的假象，不是 bug，先看真实窗口再动手「修」。

剪贴板和偏好设置：

- `NSPasteboard.changeCount` 只在写入方调用了 `clearContents`、`declareTypes` 或 `writeObjects` 时才前进，单独调用 `setString` 不会让它变化。
- 旧式的 `NSColor.write(to:)` 什么都不会发布，要用 `writeObjects([color])` 和 `readObjects(forClasses:)`。写入链接时要同时提供 `public.url` 和纯字符串，只写 URL 得不到纯文本。
- 测试里用 `UserDefaults(suiteName:)` 会在 `~/Library/Preferences` 里留下空的 plist，调用 `removePersistentDomain` 也删不掉。改用一个小的内存 `UserDefaults` 子类。

工具链：

- Xcode 27.2 / Swift 6.4.2 上，函数体只有一句 `dict[key]?.属性` 时，调试构建（`-Onone`，也就是 `swift build` 和 `swift test` 的默认配置）对不存在的键会返回垃圾值而不是 `nil`，release 构建则正常。改写成 `if let` 就没问题。之后的版本是否已修复没有确认。调试构建行为诡异而 release 正常时，先怀疑这一点。
- 这个工具链的 `swift build` 把产物放在 `.build/out/` 下面。定位可执行文件用 `swift build --show-bin-path`，`build-app.sh` 就是这么做的。

## 10. 已知限制

- 另一个工具同时响应 ⇧⌘V 时，每次粘贴和关闭面板都会多一次很短的激活切换：菜单栏闪一下，全屏应用会被切出去再切回来。这是把焦点要回来的代价。
- 应用不在沙盒里运行，因为读取其它应用复制的内容需要这样。
- 没有 iCloud 同步、链接预览、文字识别、快捷指令集成。这些是有意不做的，见 README「与 Paste 的差异」。
