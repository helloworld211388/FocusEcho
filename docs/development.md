# 从源码构建 FocusEcho

[返回首页](../README.md)

## 双端打包

在 GitHub Actions 的 [Desktop packages](https://github.com/helloworld211388/FocusEcho/actions/workflows/desktop-packages.yml) 中选择要构建的分支，手动运行工作流。默认两台构建机分别测试并生成 Apple Silicon Mac 的 DMG 和 Windows x64 的 EXE，各自附带 SHA-256 校验文件。构建产物保留 7 天，工作流不会自动发布 Release。

需要重试时，可以单独选择一个平台。Mac 构建机排队时间过长时，可以切换 `macos-26` 和 `macos-15`，也可选 `macos-26-intel`。后者在 Intel Mac 上运行 Swift 测试，由 Swift 编译器生成 arm64 应用。工作流挂载磁盘映像并检查架构、签名、版本信息和界面资源。交叉编译无法验证 Apple Silicon 上的实际运行效果。

发布前同步更新 `scripts/Info.plist`（同时递增 `CFBundleVersion`）、`Windows/Cargo.toml`、`Windows/Cargo.lock`、`ui/package.json` 和 `ui/package-lock.json` 的应用版本。将标签指向通过测试的提交，解压两个构建产物，核对校验文件后将四个文件附到同一个 Release。

## Windows

目标为 Windows 10 2004 及以上的 x64 电脑。开发需要 PowerShell 7、Node.js 22 和 npm、稳定版 Rust MSVC 工具链（`x86_64-pc-windows-msvc`）、Visual Studio C++ 桌面开发工具及 Windows SDK。运行需要 Microsoft Edge WebView2，打包需要 Unicode NSIS 3。构建脚本按锁文件安装界面依赖，运行界面测试、TypeScript 检查和 Rust 测试，再把 HTML、CSS 和 JavaScript 嵌入程序。

```powershell
git clone https://github.com/helloworld211388/FocusEcho.git
Set-Location FocusEcho
# 仅构建可执行程序和依赖许可文件
.\scripts\windows.ps1
# 生成安装包。NSIS 在 PATH 中时可省略 -MakeNSIS
.\scripts\windows.ps1 -Package -MakeNSIS 'C:\Program Files (x86)\NSIS\makensis.exe'
```

安装包与 SHA-256 文件位于 `dist/`。将 `-Package` 改成 `-Install` 会自动安装到 `%LOCALAPPDATA%\Programs\FocusEcho` 并启动。脚本不签名、不发布。卸载在 Windows 的「已安装的应用」中进行，个人记录和密钥保留在 `%LOCALAPPDATA%\FocusEcho\Data`。请勿提交该目录。

已有界面构建产物时，可以单独运行 `cargo test --locked --manifest-path Windows/Cargo.toml`。测试使用临时目录、合成图像、模拟时间和本机回环服务，不需要真实密钥，不会锁屏。修改共享 UI 后先运行 `npm --prefix ui run build`，再重新编译 Rust。

Windows 主窗口通过 Wry 加载内嵌资源。只有应用入口能使用 `Windows/src/bridge.js` 发消息。计时、托盘、悬浮窗和检查点独立于主窗口，关闭主窗口释放 WebView2，重新打开从 Rust 取状态。读屏在单独线程执行，暂停或更改隐私设置后丢弃旧线程的结果。退出应用会保存暂停进度。

## macOS 本机安装

需要 macOS 14 或更高版本。源码构建需要支持 Swift 6 的 Apple 命令行工具或 Xcode、Node.js（建议 22 或更高）和 npm。首次构建会按锁文件安装界面依赖，应用运行时无需 Node.js 或 Python。同步代码后执行下面的命令。

```bash
git clone https://github.com/helloworld211388/FocusEcho.git
cd FocusEcho
./scripts/install.sh
open "$HOME/Applications/FocusEcho.app"
```

更新时先退出 FocusEcho。脚本默认安装到当前用户的「应用程序」目录，使用本地临时签名。根据 [Apple 的签名说明](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)，这种签名只对应特定构建。长期开发建议通过环境变量 `SIGN_IDENTITY` 固定使用同一有效的 Apple 代码签名身份。

## 桌面界面

`ui/src` 是 React、TypeScript 和 [Mantine](https://mantine.dev/getting-started/) 编写的共享界面。计时、工作记录、成长报告、复盘、原则、勋章、服务及费用页面随应用打包，在本机离线加载。页面不直接请求任何外部服务。macOS 使用 AppKit 和 WKWebView，`Sources/FocusEcho/DesktopUI.swift` 将页面操作交给 Swift 的 `Workspace`，读取已有密钥、网络请求、读屏和磁盘写入均在原生端完成。

`ui/src/host.ts` 定义界面所需的数据。宿主提供 `postMessage({ action, ...参数 })` 并返回 Promise，首次收到 `ready` 返回完整状态，之后调用 `window.focusEchoUpdate(state)` 推送更新。时间戳用 Unix 毫秒表示，成长报告的起止日期使用本地日历的 YYYY-MM-DD。macOS 使用 WebKit 消息处理器，Windows 注入 `window.focusEchoHost` 并通过 `window.focusEchoTick` 单独更新倒计时。返回状态中不包含密钥。周期比较和完美日历的计算由两端共用的 `ui/src/statistics.ts` 完成。

## macOS 开发与验证

```bash
(cd ui && npm ci --ignore-scripts && npm test && npm run build)
./scripts/test.sh
./scripts/test-install.sh
swift build
```

界面测试覆盖宿主消息、时长、服务地址、价格和应用搜索。Swift 测试使用临时目录、模拟时间和替代的到时动作，无需密钥，不会调用 AI 或锁屏。命令行工具安装不完整时，测试脚本会显式加载随工具链提供的 Swift Testing 插件。

`CONFIGURATION=debug ./scripts/install.sh` 会安装「FocusEcho Preview」并单独申请权限。打包测试会检查预览版与正式版的签名标识和安装路径，不会启动任何一个版本。

## 一小时的上下文测算

以下是合成中文工作记录的压力测试。每条包含时间、应用、窗口、来源和新增文字。使用 Responses 格式、两个原则、无图片和历史，以 `o200k_base` 估算指令、材料和输出格式的输入 token 数。中间摘要由本机模拟，每段约 230 字。

| 一小时内去重后的变化 | 未压缩的全部材料 | 压缩分批后单次最高 | 旧版请求数 | 当前请求数 |
| --- | ---: | ---: | ---: | ---: |
| 60 条，每条 70 字 | 约 5,500 | 约 4,400 | 1 | 1 |
| 360 条，每条 90 字 | 约 33,700 | 约 26,900 | 4 | 1 |
| 1,440 条，每条 320 字 | 约 364,800 | 约 39,300 | 33 | 10 |

对照版本为 v1.1.0。最后一行假设同一应用每 2.5 秒都有大量新文字，输入量仍约 34.4 万 token。合并批次主要节省重复的指令和中间摘要，真正的费用还取决于重复文字比例、模型的分词方式、输出、缓存写入和超限重试。这里是离线测算，不能当作账单。

`MacTests/ReadingTests.swift` 覆盖分段、多轮汇总、超限恢复和追问回查。`MacTests/GrowthTests.swift` 验证半年边界、旧记录、手动纠正和删除。日常测试无需真实 API 密钥。

## 生成磁盘映像

本机打包默认使用当前机器的架构，可设置 `FOCUSECHO_ARCH=arm64` 指定 Apple Silicon 目标。正式发布前请在目标架构执行测试。下面的步骤额外需要 Python 3 和 dmgbuild，普通用户下载 DMG 后无需安装这两项工具。

```bash
python3 -m venv .venv
.venv/bin/python -m pip install 'dmgbuild==2.0.0'
PATH="$PWD/.venv/bin:$PATH" ./scripts/dmg.sh
(cd dist && shasum -a 256 -c *.dmg.sha256)
```

脚本在临时目录构建正式版，签名前移除调试符号，检查可执行文件架构与应用标识，生成带有「应用程序」快捷方式的 DMG，最后校验磁盘映像并输出 SHA-256 文件。生成物保存在 `dist/` 下。该脚本不会执行 Apple 公证，也不会发布到网络。

应用标识 `app.shike.focus` 和本机数据目录 `~/Library/Application Support/Shike/` 保持稳定。调试版有单独的应用标识，但默认共享上述数据目录。请使用临时数据运行自动化测试，避免在调试时改动真实记录。
