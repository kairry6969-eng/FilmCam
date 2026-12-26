# 拾光 35 · FilmCam 0.1

iOS 17+ 竖屏主摄测试项目，优先适配 iPhone 15 Pro Max。六款配方为原创风格实验，未经实物胶片校准。首次使用前请先进行下方真机验收。

## 电脑试色

直接用 Chrome 或 Edge 打开 Studio.html，点击「拍照 / 选图」导入 JPG 或 PNG。按住图像临时对比，松开恢复。滑块松开后更新渲染。导出 JPEG 是最长边 1600 像素的预览图。导出的 JSON 可通过系统「文件」传到 iPhone，在调色页导入。网页不会上传素材。Safari 的模糊与图片解码能力随版本有所差异。

## 构建与免费安装

1. 仓库的 Actions → iPhone build → Run workflow，或推送到 main。Windows 上也可在项目目录用 PowerShell 7 运行 `./Build.ps1`，它仅请求构建已推送的 main 分支，不会发布本地改动。
2. 等待成功后下载 FilmCam-iPhone，解压得到 FilmCam-unsigned.ipa。它还需要个人签名，不能通过 Safari 直接安装。无需在仓库配置苹果证书。构建失败时查看 Build for physical iPhone 中第一处 error。
3. 免费签名可选 [AltStore Classic 官方 Windows 指南](https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows)。在 Windows 安装官方要求的 Apple 驱动和 AltServer，用 USB 连接已解锁的 iPhone 并信任电脑，通过 AltServer 安装 AltStore。Apple 账号只在自己设备的签名流程中使用。按系统提示信任开发者并启用「设置 → 隐私与安全性 → 开发者模式」，如需重启请在重启后确认。
4. 将 IPA 放进 iPhone 的「文件」，保持 AltServer 运行并保持手机与电脑连接。在 AltStore Classic 的 My Apps 中点击 + 选择 IPA，等待签名安装。免费个人签名通常 7 天过期，在到期前通过 AltServer 刷新。免费账号有活跃应用数量等限制。
5. 可选用 [SideStore 官方安装指引](https://docs.sidestore.io/) 在自己设备上完成配对与刷新。不要将配对文件或账号信息上传到仓库。

## 试拍清单

- 初次允许相机。查看调色页的设备检测结果。主摄 24、28、35、48 mm 为等效取景裁切。
- 固定构图拍人像、灰卡、窗外逆光、夜景招牌。用长按对比，切换暖瓷 / 银影 / 霓虹。核对相册色偏、方向和取景裁切。
- 调整曝光、锁定白平衡，在调色面板保存本卷，重启检查。导入会替换整套配方，先备份「文件 → 我的 iPhone → 拾光相机 → my-films.json」。
- 启用同时保存原片。拍一张照片，核对两份。首次录像需允许麦克风，录制 5 秒说话和拍手，停录后保持前台，核对声音、方向和效果。再试 30 秒自动停止。
- 测试拒绝相册访问、切到后台再返回、拒绝麦克风。保存失败时检查「文件」中的本地副本，卸载前请备份。测试时请勿用于拍摄唯一的重要素材。

## 实现范围

照片为系统处理后的输入经 Core Image 与 Metal 渲染后输出 HEIF。视频在开录时切换为 1080p，停录后通过 AVVideoComposition 和 HEVC 预设导出，最长 30 秒。切到视频的最初构图与开录后可能不同。未提供 Log、RAW、4K 实时编码、前摄、横屏适配或精确色彩校准。电脑预览在 sRGB 上直接计算，手机使用同参数生成 33³ 色彩表，颗粒与扩散存在差异。

`node tools/check.mjs` 检查配方、网页内嵌数据与采样范围。更改 Assets/films.json 时同步更新 Studio.html 的 stock 数组。Apple 平台构建依赖 XcodeGen 和 Xcode。
