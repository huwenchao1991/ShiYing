# 拾影 · ShiYing

**[下载拾影 1.2.3 安装包](https://github.com/huwenchao1991/ShiYing/releases/download/v1.2.3/ShiYing-1.2.3-macOS.pkg)** · [下载 App ZIP](https://github.com/huwenchao1991/ShiYing/releases/download/v1.2.3/ShiYing-1.2.3-macOS-app.zip) · [版本说明与校验值](https://github.com/huwenchao1991/ShiYing/releases/tag/v1.2.3)

拾影是 macOS 菜单栏截图工具，适用于运行 macOS 14 或更新版本的 Apple 芯片和 Intel Mac。推荐打开 PKG，让 macOS 安装器把拾影装到「应用程序」。也可解压 App ZIP，将「拾影.app」拖入「应用程序」。从私有仓库下载需要登录有访问权限的 GitHub 账号。

## 使用

- 按 **⌥ Option + A** 框选区域或选取窗口。在设置中选择默认方式，截图时按空格切换，按 Esc 取消。
- 截图后直接打开编辑器。默认选中「方框」，还可使用箭头、椭圆、画笔、文字、马赛克和裁剪。
- 编辑后可复制到剪贴板、保存 PNG、复制并保存，或另存到指定位置。设置中可更改 PNG 默认保存位置。
- 操作完成后，通知会显示复制和保存结果。菜单栏可重新编辑上次截图或打开其他 PNG。
- 首次使用时，在「系统设置 → 隐私与安全性 → 录屏与系统录音」中允许拾影，再重新打开。此版本采用本机自签名，macOS 可能要求确认打开。使用同一签名升级时可沿用已有录屏授权。

![拾影编辑器，方框工具已选中。图中内容由测试数据生成。](ai_report/img/editor.png)

## 测试与打包

在运行 macOS 14 或更新版本的 Mac 上安装 Xcode Command Line Tools，使用已登录的图形桌面运行测试。

| 命令 | 作用 |
| --- | --- |
| `./ai_analyze/ai_build_shiying.sh test-only` | 运行截图、标注、保存、剪贴板和界面测试。仅用本地测试数据，无需发行签名 |
| `./ai_analyze/ai_shiying_fixture.sh` | 构建独立测试应用，使用示例图，跳过真实录屏和全局快捷键注册 |
| `open "ai_analyze/output/ShiYingBuild/拾影测试.app"` | 打开已构建的测试应用 |
| `./ai_analyze/ai_package_shiying.sh` | 构建通用版，运行测试并验证签名、升级和安装包，生成 PKG、App ZIP 和源码 ZIP |

测试结果在 `ai_analyze/output/ShiYingBuild/results.txt`。正式打包需在保存拾影专用签名身份的构建 Mac 上运行，产物输出到 `ai_analyze/output/`。签名私钥保存在构建 Mac 的登录钥匙串，打包脚本用公开证书指纹核对应用身份。版本号和构建号在 [Resources/Info.plist](Resources/Info.plist) 中维护。

## 代码结构

| 路径 | 内容 |
| --- | --- |
| [Sources/ShiYing/App](Sources/ShiYing/App) | 应用生命周期、菜单和截图编辑流程 |
| [Sources/ShiYing/Capture](Sources/ShiYing/Capture) | 截图、快捷键、保存和复制 |
| [Sources/ShiYing/Editor](Sources/ShiYing/Editor) | 标注、撤销、裁剪和编辑界面 |
| [Sources/ShiYing/UI](Sources/ShiYing/UI) | 设置界面和结果通知 |
| [Tests](Tests) | 截图、编辑、导出和界面测试 |
| [ai_analyze](ai_analyze) | 构建、图标生成、打包和签名验证工具 |
