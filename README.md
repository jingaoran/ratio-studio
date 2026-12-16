# 光比工作室 · Ratio Studio

A local macOS app for portrait lighting ratios, six relighting previews and non-destructive color adjustments. Built with Swift, Vision, Core Image and a bundled WebKit interface.

导入一组 RAW 或普通照片，逐张核对面部光比、比较六档光线效果并独立调色。所有处理均在 Mac 上进行，无需服务器或第三方依赖。工程不包含示例照片。

## 构建

需要 macOS 14 或以上版本、Swift 编译器及 macOS 26 或更高版本 SDK。安装相应版本的 Xcode 或 Command Line Tools，在仓库根目录运行以下命令。

```sh
zsh build.command
open "dist/光比工作室.app"
```

运行 `zsh test.command` 检查合成场景的测光、复测及颜色处理。运行 `zsh share.command` 构建 Apple 芯片和 Intel 通用压缩包。构建产物在 dist 目录，使用本地临时签名，未经 Apple 公证。首次构建会从 Assets/Icon.swift 生成应用图标。

可在本机使用自备的两张人像照片测试界面。首张须能识别面部明暗分区，测试会打开窗口并将截图与导出结果写入临时目录。

```sh
scratch="$(mktemp -d)"
zsh build.command --qa "$scratch/QA.app"
"$scratch/QA.app/Contents/MacOS/RatioStudio" "$scratch" "$HOME/Pictures/portrait-1.jpg" "$HOME/Pictures/portrait-2.jpg"
```

## 使用

- 拖入照片或按 ⌘O 多选。RAW 机型支持取决于系统解码器。读取长边最多 2400 像素，原片保持不变。
- 橙色和蓝色为受光区和阴影区。分区光比等于两区平均线性亮度之比，档差等于光比的 log₂。两点模式可自选圆形区域。读数受材质与后期曲线影响，不能直接换算成灯具功率。
- 比较 1:1、2:1、4:1、8:1、10:1 和 16:1 模拟，复测使用与原片相同的选区。点击放大，左右键切换，按住空格看原片。
- 展开「调色」调整全局与面部，按需保存 JPG。原片测算和六档参考可整批导出。详细操作见 [1.2 改动说明](1.2%20改动说明.md)。

## License

[MIT](LICENSE)
