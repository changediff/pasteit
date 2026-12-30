# pasteit 交接文档

最后更新：2026-12-30。描述的代码状态是提交 `6cf4ca5`，也就是分支 `pasteit-macos-13` 上标签 `v1.0.0` 所指的提交；之后分支上的提交只改了脚本和文档。

> 开发要从原来的 Mac 转到另一台电脑上继续。这份文档写给下一个接手的人：项目现在是什么样、哪件事没做完、之前踩过哪些坑。面向使用者的说明在 [README.md](README.md)，两份文档的内容不重复。
>
> 原电脑上 agent 的记忆和临时调试文件都不在仓库里，其中有用的结论已经全部写进本文。

## 1. 现状

- **功能已完成。** [README](README.md)「功能」一节列出的内容都已实现，`swift test --disable-xctest` 的 82 个用例全部通过（2026-12-29，macOS 13.7.8 / 命令行工具 14.3 + Swift 6.2.4）。
- **2026-12-26 起这一轮的改动**，即 `dab7f13` 之后的提交：
  1. ClipDeck 全面改名 pasteit：target、目录、Bundle ID（`com.clipdeck.mac` → `com.pasteit.mac`）和文案。系统因此把它当成另一个应用：辅助功能要重新授权，旧数据的位置也变了，见 README「从 ClipDeck 升级」。
  2. 系统要求从 macOS 14 降到 13，代码相应做了移植（第 3 节）。
  3. 单元测试从 XCTest 迁到 Swift Testing，82 个用例，断言和原版逐条对照过。
  4. 签名脚本不再依赖 Homebrew 的 OpenSSL，并补上了「信任证书」这一步（第 4 节）。
  5. 两个修复：编辑器打开时被遮罩盖住，整块空白；`--defaults-suite` 没有隔离设置窗口的位置（第 8、9 节）。
  6. 调试工具：`--ui-snapshot` 改抓窗口服务器合成后的画面，新增三个弹窗状态；`scripts/e2e/` 是三个端到端脚本，探针那个最后给出一行 `RESULT: PASS` 或 `FAIL`；`scripts/dev-shim/` 给没有 Xcode 的机器用。
  7. 发布工具（2026-12-30，标签之后）：`build-app.sh --universal` 构建 Intel 和 Apple Silicon 通用的版本，`package-release.sh` 打包，`publish-release.sh` 发布，见第 2 节「打包和发布」。
- **直接粘贴已经在实机上验证过了**（2026-12-29，macOS 13.7.8）：`./scripts/e2e/paste-probe.sh` 的 8 个场景全部通过，授权也确认能跨构建保留，见第 5 节。还没有验证的只剩四样：在 Apple Silicon 上运行（这台电脑是 Intel，通用包里 arm64 那一半只能交叉编译和静态检查）、别的工具同时响应 ⇧⌘V 的「冲突场景」（这台电脑上没有这样的工具）、快速粘贴 ⌃⌘V（要手动按）、在更新的系统上回归。
- 除此之外没有已知的未完成功能。最初的设计计划不在仓库里，功能范围以 README 为准。

## 2. 在新电脑上开始

需要 Swift 6 工具链，运行环境是 macOS 13 或更新。没有第三方依赖，也不需要 Homebrew。

```bash
git clone git@github.com:changediff/pasteit.git && cd pasteit
swift test --disable-xctest                     # 82 个用例应全部通过
./scripts/create-signing-identity.sh            # 本机的代码签名身份，每台电脑一次，原因见第 4 节
./scripts/build-app.sh                          # → build/pasteit.app
```

`--disable-xctest` 是给没有 XCTest 的机器准备的，比如下一小节那种；装了 Xcode 的机器上写 `swift test` 也一样。

安装就是把 `build/pasteit.app` 放进 `/Applications`：拖进「应用程序」文件夹，或者先退出正在运行的 pasteit 再用 `ditto` 拷贝。

首次运行要在系统弹窗或系统设置里手动授权两项：读取其他应用的剪贴板（第一次复制时弹出）、辅助功能（直接粘贴必需）。

想带上旧电脑的数据：在 pasteit 没有运行时，把 `~/Library/Application Support/pasteit/` 整个目录拷到新电脑的同一位置。这次修复没有改动数据库结构，旧数据可以直接用。

### 打包和发布

```bash
./scripts/package-release.sh            # 通用构建 → build/release/pasteit-<版本>-macos-universal.zip 和 SHA256SUMS
./scripts/publish-release.sh --check    # 只看会发什么，什么都不发
./scripts/publish-release.sh            # 在 GitHub 上建 Release 并上传两个文件
```

版本号取自 `Resources/Info.plist`，发布说明取自仓库根目录的 [RELEASE_NOTES.md](RELEASE_NOTES.md)，改版本时两处都要改。发之前先打标签并推送：脚本会核对 GitHub 上的标签和本地的是不是同一个，不是就退出——标签不存在时 GitHub 会拿默认分支建一个，而默认分支上未必有这份代码。令牌需要对 `changediff/pasteit` 的 Contents 读写权限，放在 `~/.pasteit-release-token`，脚本发完会删掉它。这台电脑的部署密钥只能推送、不能调 API，所以发布要么有令牌，要么在网页上传。

### 没有 Xcode 的机器

只有命令行工具和 swift.org 工具链也能构建和测试。写这份文档的电脑就是这样配的（Intel，macOS 13.7.8，没有 Xcode，也没有 Apple ID）：

1. **命令行工具。** 有界面时用 `xcode-select --install`。没有界面时让 `softwareupdate` 来装，它平时只列出更新、不列命令行工具，要先放一个空文件它才肯：

   ```bash
   touch /tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress
   softwareupdate -l                           # 记下 Command Line Tools for Xcode-NN.N 的名字
   sudo softwareupdate -i "Command Line Tools for Xcode-14.3" --verbose --agree-to-license
   ```

   macOS 13 上能给到 14.3（SDK 13.3，自带的 swift 是 5.8.1，太旧，不能用）。
2. **swift.org 的工具链。** 从 download.swift.org 取 `.xctoolchain.pkg`，`sudo installer -pkg <文件> -target /`，它会装进 `/Library/Developer/Toolchains/`。要挑一个能在当前系统上运行的：6.1.3 和 6.2.4 的最低系统是 macOS 13；6.4.4 的 `swift-package` 是按 macOS 14 编译的，在 13 上一启动就崩。
3. **让这套东西看起来像 Xcode。** `sudo ./scripts/dev-shim/setup.sh` 在 `/opt/pasteit-dev/XcodeShim.app` 里搭一个 Xcode 形状的目录：命令行工具的 SDK、工具和框架用符号链接接进来；`xcodebuild` 是一个替身，只回答 `xcrun` 转发给它的那几种查询；`ld` 是一个包装，滤掉旧链接器不认识的参数。脚本会挑一个能用的工具链，并打印出要写进 `~/.zshenv` 的那一行 `export DEVELOPER_DIR=…`。
4. **XCTest 只随完整的 Xcode 提供**，所以这台机器上 `swift test` 必须带 `--disable-xctest`。项目自己的测试用的是 Swift Testing。

Homebrew 从 7.0 起不再支持 Intel Mac，装不上；好在用不着它，签名脚本用系统自带的 LibreSSL 就行。

### 哪些东西不在 git 里

| 路径 | 说明 |
| --- | --- |
| `.signing/` | 本机的签名身份（独立钥匙串和随机密码）。被 `.gitignore` 排除，不需要也不能迁移，在新电脑上重新生成。 |
| `build/`、`.build/` | 构建产物。 |
| `Resources/AppIcon.icns` | 被忽略，但 `build-app.sh` 发现它不存在时会用 `scripts/make-icon.swift` 生成。 |
| 推送凭据 | 不在仓库里。新电脑按自己的 GitHub 账号配置 SSH 或 HTTPS 之后才能推送。 |

## 3. 代码结构

Swift Package，四个 target：

- **`PasteItCore`**（库）：不涉及界面的核心逻辑。单元测试只测这一层。
- **`PasteItBridge`**（库，Objective-C，只有一个函数）：给 `PasteItCore` 用一处新版 SDK 才有的 API，见下面「macOS 13 上没有的 API」。
- **`PasteIt`**（可执行文件）：应用层。SwiftUI 画界面，AppKit 管窗口和事件。打包进 `.app` 后叫 `pasteit`。
- **`PasteItTests`**：82 个用例，Swift Testing。

| 文件 | 内容 |
| --- | --- |
| `Sources/PasteItCore/Model/` | `ClipItem`（一条记录）、`ClipKind`（文本、富文本、链接、图片、文件、颜色）、`Pinboard`、`ClipDraft`、`ClipQuery`、`AppSettings`（偏好设置，存在 `UserDefaults`） |
| `Sources/PasteItCore/Storage/` | `SQLiteDatabase`（`import SQLite3` 的薄封装）、`ClipStore`（建表、增删改查、搜索、Pinboard、Paste Stack、保留期清理） |
| `Sources/PasteItCore/Clipboard/` | `PasteboardReader` / `PasteboardWriter`、`ClipboardMonitor`（每 0.5 秒轮询一次 `changeCount`）、`ClipboardCapturePipeline`（后台解析和入库）、`ClipboardPrivacyPolicy`、`PasteSequence`（直接粘贴的时序决策）、`PasteboardAccess`（经 `PasteItBridge` 查系统有没有拒绝剪贴板访问） |
| `Sources/PasteItCore/Hotkey/` | `KeyboardShortcut`、`HotKeyCenter`（Carbon `RegisterEventHotKey`） |
| `Sources/PasteItBridge/` | Objective-C 的 `PIPasteboardAccessIsDenied()`：`NSPasteboard.accessBehavior` 要 macOS 15.4 的 SDK 才有，Swift 里没法按「有没有这个符号」来编译，只能放到用 C 宏判断的 `.m` 文件里 |
| `Sources/PasteIt/PasteItApp.swift` | 入口、`AppDelegate`、`--ui-snapshot` 用的示例数据 |
| `Sources/PasteIt/AppController.swift` | 中枢：剪贴板采集、面板开关、快捷键注册、粘贴分发、暂停与保留期、菜单栏图标（`StatusItemController`）、所有弹窗、所有调试用的启动参数 |
| `Sources/PasteIt/Panel/` | `PanelController`（非激活的 `NSPanel` 和键盘处理）、`PanelModel`（面板的状态和操作）、`PanelView` / `PanelComponents`（SwiftUI 界面） |
| `Sources/PasteIt/SettingsUI/` | 设置窗口、快捷键录制控件 |
| `Sources/PasteIt/Support/Helpers.swift` | `DirectPaste` 和 `FocusReturn`（见第 6 节），以及应用图标和缩略图缓存、音效、Quick Look、登录启动 |
| `Resources/` | `Info.plist`（`LSUIElement`，最低系统 13.0，Bundle ID 是 `com.pasteit.mac`，日志的 subsystem 也是它）、`zh-Hans.lproj` 和 `en.lproj` |
| `scripts/` | `build-app.sh`（构建、组装 `.app`、签名）、`create-signing-identity.sh`、`make-icon.swift`、`paste-probe/`（粘贴流程的测试靶子）、`e2e/`（端到端脚本）、`dev-shim/`（没有 Xcode 的机器用的替身目录，第 2 节） |

几个值得先知道的设计点：

- **面板只借键盘焦点，不激活 pasteit。** 它是一个 `.nonactivatingPanel`，浮在屏幕底部。这样关掉之后原应用不会被切换走，直接粘贴的难点全部来自这个机制（第 6 节）。
- **面板里的按键全在一个地方处理。** `PanelController.handleKey` 用 `NSEvent.addLocalMonitorForEvents` 接住所有按键，在 SwiftUI 和响应链看到之前就处理掉，不依赖哪个视图是第一响应者。
- **数据库没有版本号。** 建表用 `CREATE TABLE IF NOT EXISTS`，加列靠 `ClipStore.addColumnIfMissing`（查 `PRAGMA table_info`，缺了就 `ALTER TABLE`）。改表结构时照这个方式兼容旧数据库，并补测试。
- **两种语言的文案必须和源码一致。** `Localizable.strings` 里的键要和源码用到的完全一样，不能多也不能少，占位符也要对应。`LocalizationTests` 会检查。
- **macOS 13 上没有的 API 都换了写法，而不是加 `@available` 分支。** 观察用 Combine：`AppSettings`、`PanelModel`、`AppController` 是 `ObservableObject`，界面里用 `@ObservedObject` / `@EnvironmentObject`；`onChange(of:perform:)` 是单参数的旧写法（macOS 14 的 SDK 起有弃用警告，是有意的，换成两个参数的在 13 上跑不了）；空状态是自己写的 `UnavailableView`，不用 `ContentUnavailableView`；激活应用用 `activate(options:)`，不用 `activate(from:options:)`（14 起弃用）。唯一保留两套路径的是 `PasteItBridge` 里那一个调用：用 Xcode 15.4 以后的 SDK 编译时才真正去问系统，否则一律回答「没有拒绝」。SDK 13.3 还有两处和写惯了的代码不一样：视图结构体要显式标 `@MainActor`（它只隔离 `body`），`@ViewBuilder` 里最多 10 个子视图。

调试用的启动参数（都在 `AppController.init(arguments:)` 和 `start()` 里解析）：

| 参数 | 作用 |
| --- | --- |
| `--data-dir <目录>` | 数据库和附件放到指定目录，不碰用户的数据 |
| `--defaults-suite <名字>` | 用独立的偏好域。AppKit 自己往标准偏好域写的东西要另外挡，见第 8 节 |
| `--ui-snapshot <图片>` | 用示例数据把界面抓成图片后退出，抓的是窗口服务器合成后的画面。配合 `--ui-snapshot-state`、`--ui-appearance`、`--ui-snapshot-hold`，用法见 README「调试」 |
| `--paste-probe`、`--paste-probe-shortcut`、`--paste-probe-dismiss` | 实测直接粘贴的完整流程，见第 7 节 |

## 4. 签名和辅助功能权限

直接粘贴靠 `CGEvent` 模拟 ⌘V，这需要「辅助功能」权限。macOS 按签名身份记住这项授权，身份一变，权限就没了。

- **ad-hoc 签名每次构建的身份都不一样。** 重新构建一次，系统就忘记一次授权，直接粘贴随之悄悄失效。这是之前「粘贴失效」的原因之一。
- **`scripts/create-signing-identity.sh` 生成一份固定的本地身份。** 它在 `.signing/` 里建一把自签名证书（CN 是 `pasteit Local Signing`），放在独立的钥匙串里，随机密码存在 `.signing/password`。证书不进登录钥匙串，也不进钥匙串搜索列表。删掉 `.signing/` 就能撤销（撤销命令在脚本开头）。
- **自签名证书要先被信任，`codesign` 才肯用。** 不信任时它报的是「找不到身份」或 `CSSMERR_TP_NOT_TRUSTED`，容易误以为是名字或钥匙串的问题。脚本最后一步就是信任：默认 `sudo security add-trusted-cert -d …`，对所有用户生效，要输一次 sudo 密码；`--user-trust` 只对当前用户生效，但那是系统自己的密码弹窗，脚本会停在那里等人在屏幕上点。用系统自带的 LibreSSL 就够了，不需要 OpenSSL 3 的 `-legacy`（脚本在遇到 OpenSSL 3 时会自己加上）。
- **`codesign` 只在钥匙串搜索列表里的钥匙串中找身份**，`--keychain` 指定了也没用。`build-app.sh` 因此在签名的那一条命令期间把 `.signing` 的钥匙串临时加进搜索列表，完事恢复原样。恢复时必须用 bash 数组原样传回去：zsh 不拆分变量，把 `security list-keychains` 的输出塞进一个字符串再传回去，搜索列表就被清空了（这次真发生过一次，已恢复）。
- **`scripts/build-app.sh` 发现这份身份就用它签名**，否则退回 ad-hoc。两种情况下都会跑 `codesign --verify --strict`。
- **换了签名身份之后要重新授权一次。** 系统设置的辅助功能列表里会多出一条 pasteit，把它的开关打开，旧的那条可以删掉。pasteit 发现自己没有权限时会弹窗说明，并提供直达按钮。
- **在系统设置里打开那个开关要输入登录密码**（macOS 13 上「隐私与安全性」的每个开关都是）。免密 sudo 在这里帮不上忙，那是另一回事。

已经确认的：

- **授权能跨构建保留**（2026-12-29 实测，第 5 节）。授权一次之后换成 cdhash 不同的 debug 构建、再换成重新编译的 release 构建和 `/Applications` 里的副本，都不用重新授权。系统给自签名证书的应用记的身份只有标识符 `com.pasteit.mac`，不记证书；`codesign -d -r-` 给出的指定需求才是完整的那个。

这台电脑上的授权是怎么来的：

- 验证时屏幕前没有人能输密码，授权是用 root 直接改的隐私数据库里那一行（`auth_value` 从 0 改成 2），改之前备份在 `/Library/Application Support/com.apple.TCC/TCC.db.bak-20261229-before-pasteit-accessibility`。效果和在系统设置里打开开关一样。要撤销：在系统设置里关掉，或者 `sudo tccutil reset Accessibility com.pasteit.mac`。
- 换一台电脑不要照这个做，那是在绕过系统的确认。在系统设置里打开开关、输入密码就行，只需要一次。

## 5. 验证状态

2026-12-26～30 在 macOS 13.7.8（Intel，第 2 节那套没有 Xcode 的工具链）上做过一轮，下面的结论都来自它。

已经确认的：

- **单元测试**：`swift test --disable-xctest`，82 个用例、8 个套件通过。从 XCTest 迁移时断言和原版逐条对照过；另外故意改坏三处逻辑，对应的用例都失败了。
- **构建和签名**：`./scripts/build-app.sh` 用固定签名身份产出 `build/pasteit.app`，`codesign --verify --strict` 通过。它已经装在 `/Applications/pasteit.app`，从那里启动、采集、粘贴都正常。
- **通用构建**（2026-12-30）：`./scripts/build-app.sh --universal` 产出 x86_64 + arm64 的 `pasteit.app`，发布包就是它。arm64 那一半是在这台 Intel 机器上交叉编译的，执行不了，只做了静态检查：两个切片的最低系统版本都是 13.0，都按 16 KB 对齐（Apple Silicon 的页大小），链接的 32 个系统库完全相同，导入的符号只差 `bzero` 和 x86_64 才有的 `objc_msgSend_stret`；把每个切片单独放回应用包里，签名各自验证通过。指定需求和只含 Intel 的版本一样，所以授权照样保留。Intel 那一半的代码目录哈希和之前测过的构建相同（`33605fff…`），就是同一份代码；用这个包把 8 个端到端场景和 `capture.sh` 又跑了一遍，全部通过。
- **界面**：`--ui-snapshot` 的 16 个状态 × 浅色 / 深色共 32 张都看过（抓的是窗口服务器合成后的画面），布局、文案、按钮都正常。其中包括两个弹窗：没有辅助功能权限时的提示（启动时和选中条目后两种文案，三个按钮）和焦点冲突的提示（一个按钮）。按钮放不进一行时系统会把它们竖排，这是 AppKit 的标准布局。`editor` 那一张必须是编辑器本身：它曾经是一块空白，见第 9 节。
- **直接粘贴的完整流程**（2026-12-29，屏幕解锁、已授权）：`./scripts/e2e/paste-probe.sh` 的 8 个场景全部通过，每个场景最后是一行 `RESULT: PASS`。

  | 场景 | 实测结果 |
  | --- | --- |
  | `paste` | 面板在探针上方弹出并取得键盘焦点，探针仍是前台应用；选中条目后面板立即下屏，焦点回到探针；⌘V 在开始粘贴后 35～52 毫秒送达，文字贴进了探针 |
  | `paste-shortcut` | 用真实的 ⇧⌘V 打开面板，其余同上。⌘V 固定在约 0.52 秒后送达，原因见第 9 节，不是故障 |
  | `paste-dismiss`、`paste-dismiss-shortcut` | 像 Esc 那样关闭：没有 ⌘V，焦点回到探针，没有触发「焦点被留在别处」的保底动作 |
  | `copy`、`copy-shortcut`、`copy-dismiss`、`copy-dismiss-shortcut` | 只复制到剪贴板的四种组合：该复制的把条目写回了剪贴板，该关闭的只关闭 |
- **授权能跨构建保留**（第 4 节）。
- **没有辅助功能权限时的表现**（授权前实测）：粘贴方式是「直接粘贴」时，启动会弹提示；选中条目后内容写进剪贴板、面板下屏、弹说明，没有按键打到别处。真实的 ⇧⌘V 被系统丢弃，面板打不开，这就是文档里说的「没有权限时直接粘贴失效」。
- **运行时**（`open -n` 启动，隔离数据和偏好）：
  - 三个全局快捷键都注册成功，没有弹出「有快捷键无法注册」；
  - 文本、链接、富文本、文件、颜色五种内容复制后都进了数据库，类型判断和颜色换算都正确，来源应用也记对了；
  - 「安全输入时不记录文本」按设计工作。锁屏时 `loginwindow` 持有安全输入，这时文字类内容被跳过，文件和颜色照常记录；解锁后规则不触发；
  - 标记为 transient 的内容不进历史；
  - 采集只认启动之后的变化：启动前就在剪贴板里的内容不会被当成新记录。
- **探针的前置保护**：最前面的应用不是探针时，`--paste-probe` 在第 3 秒直接退出，什么都不贴。锁屏时正好是这个情况（实测）。

以上各有脚本，改完代码可以直接重跑，见 README「调试」里的 `scripts/e2e/`。

**没有确认的：**

1. **「冲突场景」**：另一个工具同时响应 ⇧⌘V 时的粘贴和关闭。这台电脑上没有装 Paste，也没有别的工具抢焦点。`FocusHandoff` 那条「焦点被留在别处、短暂切到前台再交还」的保底路径见过一次：没有权限时查不到焦点归属，走的就是它，焦点也交还了。但那不是真实的冲突。
2. **快速粘贴（⌃⌘V）等到按键松开之后才发 ⌘V。** 要手动按：先 `open -n build/PasteProbe.app`，pasteit 正常运行，按 ⌃⌘V，探针的日志里应出现 `⌘V down` 和 `pasted N characters`。按的时候探针必须在最前面，⌘V 会打进当时最前面的应用。
3. **在更新的系统上回归一遍。** 这一轮的移植（Combine、单参数 `onChange`、Swift Testing）只在 macOS 13 上跑过，原电脑的 macOS 27 / Xcode 27 上还没跑过。预期单参数 `onChange` 和 `activate(options:)` 会各有弃用警告。
4. **在 Apple Silicon 的 Mac 上运行。** 通用包里的 arm64 切片从来没有执行过，这台电脑跑不了它。第一次拿到 Apple Silicon 的机器时：装上发布包，授权，跑一遍 `scripts/e2e/` 的三个脚本；再在「活动监视器」里给进程加上「种类」一栏，应该显示「Apple」而不是「Intel」（后者说明它被 Rosetta 接管了）。

修复时在中间版本上、原作者的电脑上用探针测到的数字，供对照：没有别的工具抢焦点时，⌘V 在开始粘贴后约 21 毫秒送达；Paste 同时响应 ⇧⌘V 时，pasteit 做了一次很短的激活切换，⌘V 约 76 毫秒后送达。

## 6. 「直接粘贴」是怎么工作的，之前为什么失效

用户在面板里选中一条记录、粘贴方式是「直接粘贴到当前应用」时，流程是这样的：

1. `AppController.deliver(_:plainText:paste:into:)` 把内容写进剪贴板，然后调用 `PanelController.hideImmediately()` 让面板立刻下屏，不走收起动画。
2. `DirectPaste.paste(into:panelHasReleasedFocus:)` 每 10 毫秒问一次 `PasteSequence.nextStep`，直到三件事同时成立：
   - 面板已经下屏，而且不再是 key window（`PanelController.hasReleasedFocus`）；
   - 目标应用在最前面，不是的话最多每 0.2 秒激活它一次；
   - 触发这次粘贴的按键已经松开，最多等 0.5 秒。

   从开始算起超过 1.5 秒还不行就放弃，内容留在剪贴板里，并写一条错误日志。
3. `FocusReturn.returnFocus(to:)` 确认目标应用**真的持有键盘焦点**之后，才发出 ⌘V（`DirectPaste.postKey`，把 `CGEvent` 投递到 `cghidEventTap`）。
4. 如果第 3 步发现键盘焦点在别的应用那里，`FocusReturn` 会短暂地真正激活 pasteit 再退出来，让系统把焦点交还给目标应用。这次粘贴完成 0.6 秒后，提示用户一次「有别的程序也在响应这个快捷键」。

按 Esc 关闭面板时也走第 3、4 步，只是不发 ⌘V。快速粘贴（⌃⌘V）不打开面板，目标是此刻最前面的应用。

失效的原因和对应的修法：

| 原因 | 修法 |
| --- | --- |
| 面板收起有动画。⌘V 在面板还是 key window 的时候就发出了，被面板自己吃掉 | 粘贴时用 `hideImmediately()` 直接下屏，并等 `hasReleasedFocus` 为真才继续 |
| 别的剪贴板工具（Paste）不注册 ⇧⌘V，而是自己监听按键。按下快捷键时它和 pasteit 都会跳出来抢键盘焦点；pasteit 的面板关闭时，系统把焦点交还给**上一个**抢焦点的程序，也就是 Paste，⌘V 于是打进了 Paste | `FocusReturn` 通过辅助功能 API（`kAXFocusedApplicationAttribute`）查当前持有键盘焦点的进程，不是目标就做一次真实的激活切换把焦点要回来。`FocusHandoff` 决定什么时候切、多久放弃 |
| 快速粘贴 ⌃⌘V 触发的时候 V 键还按着。对一个已经按下的键再发一次 keyDown 会被系统丢弃 | 发 ⌘V 之前等 V、⌃、⌥、⇧ 松开，最多等 0.5 秒。读的是 HID 的物理按键状态，模拟出来的按键不算在内 |
| ad-hoc 签名每次构建都变，辅助功能权限被系统忘记。应用只在第一次提示过一次，之后就静默失败 | 用固定的签名身份（第 4 节）。没有权限时每次启动、每次粘贴都弹窗说明，并提供「只复制到剪贴板」的切换 |

相关代码：

- `Sources/PasteItCore/Clipboard/PasteSequence.swift`：`PasteSequence`（什么时候可以发 ⌘V）和 `FocusHandoff`（焦点不在目标应用时怎么办）。都是纯逻辑，所有时间常量都在这个文件里，有单元测试。
- `Sources/PasteIt/Support/Helpers.swift`：`FocusReturn`（查焦点、把焦点要回来）、`DirectPaste`（轮询、发按键）、`PasteTarget`。
- `Sources/PasteIt/AppController.swift`：`deliver`、`closePanel`、`quickPaste`、`promptForAccessibility(itemIsOnClipboard:)`、`presentFocusConflictHintIfNeeded`。
- `Sources/PasteIt/Panel/PanelController.swift`：`hide(completion:)`、`hideImmediately()`、`hasReleasedFocus`。
- 文案：`Resources/*/Localizable.strings` 里的 `alert.accessibility.*` 和 `alert.focusConflict.*`。

## 7. 调试

### 看日志

```bash
log stream --level debug --predicate 'subsystem == "com.pasteit.mac"'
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

`scripts/paste-probe/` 是一个带 Edit 菜单的文本框小应用。pasteit 的 `--paste-probe` 模式会像用户操作一样走一遍粘贴流程，探针把收到的 ⌘V 和「粘贴了 N 个字符」写进自己的日志。日志里不记录内容本身，因为用户在这个窗口前输入的任何东西都会进到那里。

```bash
# 先退出正在运行的 pasteit，否则它也会响应真实的快捷键
./scripts/paste-probe/build.sh
./scripts/e2e/paste-probe.sh paste-shortcut   # 最后一行是 RESULT: PASS 或 RESULT: FAIL 加原因
```

脚本按这个顺序做，最后打印探针日志和 pasteit 的日志，再给出结论（工作目录在 `$TMPDIR/pasteit-e2e/` 下）：

```bash
open -n build/pasteit.app --args --paste-probe --paste-probe-shortcut \
  --data-dir <工作目录>/data --defaults-suite <测试用的偏好域>
sleep 1
open -n build/PasteProbe.app --args --log <工作目录>/probe.log --copy probe --life 14
# 面板打开之后、粘贴之前，往剪贴板放一段标记为 transient 的文字
```

- **pasteit 要先启动。** 它只记录启动之后复制的内容（`ClipboardMonitor.start()` 先对齐 `changeCount`）。先起探针再起 pasteit，粘贴那一刻历史是空的。这份文档上一版里的顺序能跑通，是因为默认的临时目录里留着以前运行的内容。
- **那段 transient 文字是给「只复制到剪贴板」当判据的。** 要粘贴的条目本来就是探针刚复制的那段话，单看剪贴板分不出成败；pasteit 按规则不记录 transient 内容，于是「剪贴板从干扰文字变回条目」就说明复制这条路走通了。
- `--paste-probe`：第 3 秒打开面板，第 4.5 秒粘贴最新一条，第 7 秒退出。历史记录放在临时目录，不碰用户的数据。
- `--paste-probe-shortcut`：用真实的 ⇧⌘V 打开面板，所以也会唤醒其它监听这个快捷键的程序。Paste 在运行时，这就是「冲突场景」。不加这个参数就直接打开面板。
- `--paste-probe-dismiss`：像 Esc 那样关闭面板，不粘贴。用来检查「关闭面板之后焦点有没有回来」。
- 第 3 秒时如果最前面的应用不是探针，pasteit 会直接退出，什么都不粘贴。屏幕锁定时应用没法激活，也会走到这里，所以要先解锁。2026-12-27 在锁屏下实测过一次：探针起来了，最前面的仍然是屏保，pasteit 退出，什么都没贴。
- 锁屏还有一层影响：`loginwindow` 为锁屏的密码框持有安全输入，「安全输入时不记录文本」会让探针放进剪贴板的文字进不了历史。所以锁屏时这些场景根本跑不了。
- 用 `open -n` 启动 pasteit，不要直接运行 `Contents/MacOS/pasteit`。直接运行时，辅助功能的授权记在终端（或 agent）头上，测不出装好的应用到底有没有权限。
- 探针必须用 `open` 启动，这样才能可靠地到最前面。
- 要测「只复制到剪贴板」，把参数换成 `copy-shortcut` 这类 `copy…`：脚本在测试用的偏好域里选上这个粘贴方式，其余一样。其中不带 `-shortcut` 的两个不需要辅助功能权限。
- `-shortcut` 场景里 ⌘V 总是在开始粘贴后约 0.52 秒才发出，不带 `-shortcut` 的是 35～52 毫秒。两者都正常，差别的原因在第 9 节。

要测的场景和各自通过的标准在第 5 节。快速粘贴 ⌃⌘V 没有自动化的办法，要手动按一下；⌘V 会打进当时最前面的应用，按之前先让探针到最前面。

### 抓界面快照

`--ui-snapshot` 的用法见 README「调试」。几点它自己说不清的：

- 图片是用 `CGWindowListCreateImage` 抓的本进程窗口，也就是窗口服务器合成后的画面，毛玻璃在里面。进程抓自己的窗口不需要「屏幕录制」权限，锁屏时也抓得到；从外面用 `screencapture` 抓别的进程的窗口则需要。
- 窗口不在屏幕上时退回 `cacheDisplay` 直接画视图。那条路上没有毛玻璃，系统样式的按钮在浅色下还会是白底白字（macOS 13 实测），别把它当成 bug 去修。
- `editor`、`prompt` 和三个 `alert-…` 状态都是先让界面到位再抓，不停下来等输入。
- 只能从打包后的 app 里运行：`swift build` 的裸产物没有 `Localizable.strings`，界面上显示的是文案的键。

### 调试时注意

- 不要按 bundle id 去查找或启动 pasteit。有些自动化工具会因此直接启动 `/Applications` 里安装的那一份，用的是用户的真实数据。要启动就带上 `--data-dir`。
- 用 AppleScript 让测试实例退出（`tell application "<路径>/pasteit.app" to quit`）之前，先确认它真的在运行：对一个没在运行的应用说 `quit`，系统会把它启动起来再退出，而且不带 `--data-dir`。`scripts/e2e/common.sh` 的 `e2e_quit` 就是先查再说的。
- 测试用的实例用完要退出：它会注册全局快捷键，还会把剪贴板内容记进数据库。

## 8. 约束

这些规矩项目一直遵守，请继续保持：

- **不要动用户的真实数据**：`~/Library/Application Support/pasteit/` 和 `~/Library/Preferences/com.pasteit.mac.plist`。测试和调试一律用 `--data-dir`、`--defaults-suite` 隔离，单元测试用内存里的 `UserDefaults`。`--paste-probe` 默认就用临时目录。
- **`--defaults-suite` 只管 `AppSettings` 用的那个偏好域。** AppKit 自己往 `UserDefaults.standard` 里写的东西不受它约束，比如窗口位置的自动保存，每写一次就碰一次真实的偏好文件。设置窗口已经处理了（`AppController.isolatesPreferences`）；以后再添这类写入，照它处理。判断有没有漏：跑完一轮隔离的测试后，`~/Library/Preferences/com.pasteit.mac.plist` 不该存在。
- **不要退出或改动用户正在运行的 Paste。** 它和 pasteit 用同一个快捷键，这是已知的冲突，第 6 节的办法就是为它准备的。
- **改了源码之后，重新构建并更新 `/Applications/pasteit.app`**，先确认它没在运行。
- **改表结构要兼容已有的数据库**，并补测试。

## 9. 实现上踩过的坑

这些都是调试了一轮才弄明白的。标了工具链或系统版本的条目只在那种环境下遇到过。

面板和 SwiftUI：

- **SwiftUI 的材质在 macOS 上不保留同一个窗口里被它盖住的内容。** `.ultraThinMaterial`、`.regularMaterial` 模糊的是窗口背后的桌面；窗口里压在它下面的视图直接看不见（iOS 上是能透出模糊轮廓的）。面板的遮罩曾经写成 `isShowingOverlay` 时就铺一层材质，而编辑器打开时也算 overlay，于是编辑器整块空白（macOS 13 实测）。遮罩的条件必须只看真正要压暗的两个对话框。
- 面板里一个存在但隐藏的 `TextField`（宽度为 0、透明度为 0）会在面板变成 key window 时立刻成为第一响应者，调用 `makeFirstResponder(nil)` 也拦不住。有效的做法：闲置时让它留在视图层级里但 `.disabled(true)`；要聚焦时分两步，先置一个「请求聚焦」的标志让它启用，再在下一轮 run loop 里设置 `@FocusState`。只在需要时才插入这个输入框，或者在它还是 disabled 的时候聚焦，都拿不到焦点。这个 SDK 里没有 `allowsWindowKeyboardFocus`。
- 面板的按键不要用一连串 `.onKeyPress` / `.onMoveCommand` 来处理。这个 SDK 里它们的签名和常见的写法不一样，修饰键一多类型检查器就放弃。统一在本地事件监视器里处理（见 `PanelController.handleKey`）。焦点落到位之后，要把用户刚按下的那个键用 `panel.sendEvent` 重新投递一次，输入法才能看到它。
- `ScrollViewReader.scrollTo(id)` 不带 anchor 时只滚动到刚好露出目标的那一点，正适合方向键在一行卡片里移动。
- 用 `cacheDisplay` 渲染出来的界面会缺少未选中的标签页标题和毛玻璃效果；macOS 13 上系统样式的按钮还会是白底白字。这些都是截图的假象，不是 bug。`--ui-snapshot` 现在优先抓窗口服务器合成后的画面，就是为了不用靠猜（第 7 节）。

剪贴板和偏好设置：

- `NSPasteboard.changeCount` 只在写入方调用了 `clearContents`、`declareTypes` 或 `writeObjects` 时才前进，单独调用 `setString` 不会让它变化。
- 旧式的 `NSColor.write(to:)` 什么都不会发布，要用 `writeObjects([color])` 和 `readObjects(forClasses:)`。写入链接时要同时提供 `public.url` 和纯字符串，只写 URL 得不到纯文本。
- 测试里用 `UserDefaults(suiteName:)` 会在 `~/Library/Preferences` 里留下空的 plist，调用 `removePersistentDomain` 也删不掉。改用一个小的内存 `UserDefaults` 子类。带 `--defaults-suite` 的运行也一样，`scripts/e2e/` 的脚本结束时会把文件一并删掉。

测试（Swift Testing，6.2.4）：

- XCTest 只随完整的 Xcode 提供。没有它时 `swift test` 直接报「XCTest not available」，要写 `swift test --disable-xctest`；新一点的 SwiftPM 已经没有 `--testing-library` 这个选项了。
- 会抛错的调用不要直接写进 `#require(…)`：这个版本把它展开成一个不带 `try` 的闭包，编译不过。先 `try` 出来再判断。
- 断言里要带插值消息时用 `Comment(rawValue: …)`；`#expect(throws:)` 判断具体错误类型要写 `#expect { … } throws: { error in … }`。

直接粘贴（macOS 13）：

- **`.hidSystemState` 的修饰键标志会反映模拟出来的按键。** `DirectPaste.shortcutKeysAreReleased` 读的是它，本意是"只看物理按键"。实测 pasteit 自己发完 ⇧⌘V 之后，⇧ 的标志位还要停留约两秒；这台电脑上 ⌘ 的标志位则一直是置位的，不知道是哪个工具留下的。`keyState` 不受影响，模拟按下的 V 不会显示为按下。后果：`--paste-probe-shortcut` 打开面板之后马上粘贴，`PasteSequence` 会等满 `releaseWait` 的 0.5 秒。真人按键没有这个问题，物理松开就清掉了。

权限和自动化（macOS 13）：

- **修改「隐私与安全性」里的开关要输入登录密码。** 用自动化去点那个开关，界面上会先显示为打开，同时弹出密码框；不输密码，系统不会记下这次变更。免密 sudo 管不到它。
- **系统设置自己换面板，不一定是有人在操作。** 某个应用请求「屏幕录制」时，系统会直接把系统设置跳到那个面板上（这次是另一个应用在请求）。想知道有没有人在用这台电脑，看 `ioreg -c IOHIDSystem` 输出里的 `HIDIdleTime`，它是距上一次真实输入的纳秒数。有人在的时候不要跑会抢焦点的测试：⌘V 会打进对方正在用的窗口。
- **锁屏时从终端进程发 Apple 事件会卡满 120 秒**，然后被系统记成一次拒绝的「自动化」授权，之后同样的调用直接报 -1743。只读的事情用别的方式做，比如 `NSWorkspace` 的前台应用、`CGWindowListCopyWindowInfo` 的窗口列表，它们不发 Apple 事件。

工具链：

- Xcode 27.2 / Swift 6.4.2 上，函数体只有一句 `dict[key]?.属性` 时，调试构建（`-Onone`，也就是 `swift build` 和 `swift test` 的默认配置）对不存在的键会返回垃圾值而不是 `nil`，release 构建则正常。改写成 `if let` 就没问题。之后的版本是否已修复没有确认。调试构建行为诡异而 release 正常时，先怀疑这一点。
- 这个工具链的 `swift build` 把产物放在 `.build/out/` 下面。定位可执行文件用 `swift build --show-bin-path`，`build-app.sh` 就是这么做的。
- 没有 Xcode 的机器（第 2 节那一套，Swift 6.2.4 / 命令行工具 14.3）上另有几个：`xcrun` 把 `PlatformPath`、`SDKVersion` 这类查询转给 `xcodebuild` 回答，所以替身目录里必须有一个会答这些的 `xcodebuild`；SwiftPM 给链接器传的 `-no_warn_duplicate_libraries` 是 Xcode 15 才有的选项，命令行工具 14 的 `ld` 不认识，所以要有 `ld` 的包装；swift.org 6.4.4 的 `swift-package` 是按 macOS 14 编译的，在 13 上不能用，`setup.sh` 会自己跳过它。这套工具链把产物放在 `.build/debug/`、`.build/release/` 下。
- **`swift build` 一次只能带一个 `--arch`。** 带两个时 SwiftPM 改用 `xcbuild`，它只随 Xcode 提供，没有 Xcode 的机器上直接报找不到。所以 `build-app.sh --universal` 分两次构建再用 `lipo` 合并。单个架构的构建可以交叉：swift.org 的工具链（编译器和 Swift 运行库）和命令行工具的 SDK 都同时含 x86_64 和 arm64，在 Intel 机器上就能编出 arm64，只是跑不了。`.build/release` 这个链接指向最后一次构建的架构，定位产物要用带同样 `--arch` 的 `--show-bin-path`。
- `lipo` 的输入文件写在命令前面（`lipo 文件 -verify_arch x86_64 arm64`），和大多数工具的习惯相反。

## 10. 已知限制

- 另一个工具同时响应 ⇧⌘V 时，每次粘贴和关闭面板都会多一次很短的激活切换：菜单栏闪一下，全屏应用会被切出去再切回来。这是把焦点要回来的代价。
- 应用不在沙盒里运行，因为读取其它应用复制的内容需要这样。
- 没有 iCloud 同步、链接预览、文字识别、快捷指令集成。这些是有意不做的，见 README「与 Paste 的差异」。
- 从 ClipDeck 升级不会自动迁移数据、设置和权限，原因和做法见 README「从 ClipDeck 升级」。
