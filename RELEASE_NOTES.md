pasteit 的第一个公开版本：ClipDeck 换了名字，系统要求降到 macOS 13。

## 下载

`pasteit-1.0.0-macos-universal.zip`，解压后把 `pasteit.app` 拖进「应用程序」文件夹。校验和在同目录的 `SHA256SUMS` 里：`shasum -a 256 -c SHA256SUMS`。

- 运行环境是 macOS 13 或更新。
- 这是通用构建，Intel 和 Apple Silicon 的 Mac 都原生运行。Apple Silicon 那一半是在 Intel 机器上交叉编译的，没有在 Apple Silicon 上实际运行过，见下面「验证情况」。
- 应用没有经过 Apple 公证，第一次直接双击会被系统拦下。在应用上右键选「打开」，或者到 系统设置 › 隐私与安全性 里点「仍要打开」（macOS 15 起只有后一种办法）。也可以直接去掉隔离属性：`xattr -dr com.apple.quarantine /Applications/pasteit.app`。
- 打开后有两项授权：第一次复制时允许访问剪贴板；「直接粘贴到当前应用」需要 系统设置 › 隐私与安全性 › 辅助功能 里的开关。没有这项权限时，pasteit 在每次启动和每次粘贴时都会说明，不会悄悄失败。

## 相对 ClipDeck 的变化

- **改名**：应用、Bundle ID（`com.clipdeck.mac` → `com.pasteit.mac`）和数据目录都变了，系统把它当成另一个应用。
- **系统要求从 macOS 14 降到 13。**
- **修复**：打开编辑器（新建文本、编辑文本）时面板整块空白。
- **开发方面**：单元测试迁到 Swift Testing；支持只有命令行工具和 swift.org 工具链的开发环境；新增端到端测试脚本。

## 从 ClipDeck 升级

- **辅助功能权限**要重新打开一次；需要授权「读取其他应用的剪贴板」的系统上，那个授权也要重新给。
- **快捷键等设置**恢复为默认。想沿用旧的，在 pasteit 没有运行时执行：`defaults export com.clipdeck.mac - | defaults import com.pasteit.mac -`
- **历史记录**还在原来的位置。先退出 ClipDeck 和 pasteit，再把 `~/Library/Application Support/ClipDeck/` 改名为 `pasteit`。数据库格式没有变。

## 验证情况

在 macOS 13.7.8（Intel）上做过完整验证：82 个单元测试通过；直接粘贴的 8 个端到端场景（干净粘贴、用真实快捷键粘贴、关闭面板、只复制到剪贴板的四种组合）全部通过；授权之后换成不同的构建，权限仍然保留。

发布包里的 Intel 部分就是验证时用的那份代码；用发布包本身把 8 个端到端场景又跑了一遍，全部通过。Apple Silicon 部分只做了静态检查：架构、最低系统版本（13.0）、16 KB 对齐、链接的系统库（和 Intel 部分一致）和签名。

没有验证的：**在 Apple Silicon 的 Mac 上运行**；别的剪贴板工具同时响应 ⇧⌘V 的「冲突场景」；快速粘贴 ⌃⌘V；macOS 14 及更新的系统——这一版没有在它们上面回归过。

## 已知限制

- 应用不在沙盒中运行，因为读取其他应用复制的内容需要这样。
- 另一个工具也在响应 ⇧⌘V 时，每次粘贴和关闭面板会多一次很短的激活切换。
- 没有 iCloud 同步、链接预览、文字识别、快捷指令集成。这些是有意不做的，见 README「与 Paste 的差异」。
