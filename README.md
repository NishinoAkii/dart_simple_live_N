## 本应用永久免费。

简体中文 | [English](README.en.md)

<p align="center">
    <img width="128" src="/assets/logo.png" alt="Simple Live logo">
</p>
<h2 align="center">simple_live_N</h2>

<p align="center">
简简单单的看直播
</p>

simple_live_N 是 [Simple Live](https://github.com/xiaoyaocz/dart_simple_live)（作者 [xiaoyaocz](https://github.com/xiaoyaocz)）的修改版，以上游 1.11.7 版本为基础，依照 GPL-3.0 协议发布。在上游功能的基础上，本项目新增了以下功能。

![浅色模式](/assets/screenshot_light.jpg)

![深色模式](/assets/screenshot_dark.jpg)

## 主要新功能

- [直播源订阅](https://github.com/NishinoAkii/dart_simple_live_N-sources)：每个平台由一个脚本接入，脚本更新后无需重新安装 App；“全部更新”可一次检查并更新所有订阅中的直播源。
- 清晰度与登录：可选择获取清晰度和播放地址时是否使用登录账号，登录后可观看需要登录的清晰度；平台实际提供的清晰度与所选不同时，聊天区会显示提示。YouTube 直播支持 1440p 和 4K。
- 追帧加速：画面落后时适当提高播放速度，使画面接近实时。
- Kick 直播回放：在直播间的“回放”页观看主播的直播回放和精彩片段，并同步显示聊天记录；观看时可截图、录屏和导出弹幕。
- 多设备同步：关注、观看记录、设置和直播源订阅通过 WebDAV 或局域网同步，不同时区的设备之间按本机时区换算时间。
- 画中画弹幕：Android 和 iOS 的画中画小窗中也可显示弹幕，弹幕样式可单独设置。
- 多窗口：电脑上最多同时打开 6 个直播间；在 Windows 上视频由 Direct3D 11 直接渲染，CPU 占用更低。
- 键盘操作：电脑上可用方向键选择项目，Enter 打开，空格弹出菜单，在直播间中还可切换侧栏标签和关注的直播间。按 Esc 可一键静音，也可设为静音并隐藏所有窗口。
- 多语言界面：内置简体中文、繁体中文和英文，日语、西班牙语等[翻译](https://github.com/NishinoAkii/dart_simple_live_N-sources)可在 App 内下载。
- 电视版：支持 Twitch、Kick、YouTube、WebDAV 同步和直播源订阅，服务器和订阅地址可用手机扫描电视上的二维码填写；部分电视有声音无画面时自动改用 ExoPlayer 播放。

此外新增了 Twitch、Kick、YouTube 等平台和 Linux 版本，各版本的更新内容见 [Releases](https://github.com/NishinoAkii/dart_simple_live_N/releases)。

![首页](/assets/screenshot_n_home.jpg)

## 支持的直播平台

- 虎牙直播

- 斗鱼直播

- 哔哩哔哩直播

- 抖音直播

- Twitch、Kick、YouTube（新安装时默认隐藏，可在“主页设置”的平台列表中开启，电视版在“设置 → 界面 → 平台”中开启）

- 其他平台可通过直播源订阅接入

## 支持的系统

- [x] Android
- [x] iOS
- [x] Windows `BETA`
- [x] MacOS `BETA`
- [x] Linux `BETA`
- [x] Android TV `BETA`

## 项目结构

- `simple_live_core`：项目核心库，负责获取各平台的直播信息和弹幕。
- `simple_live_console`：基于 simple_live_core 的控制台程序。
- `simple_live_app`：基于核心库实现的 Flutter App 客户端。
- `simple_live_tv_app`：基于核心库实现的 Flutter Android TV 客户端。

## 环境

Flutter: `3.50.0`

## 运行要求

| 系统 | 要求 |
|---|---|
| Windows | Windows 10 或更高版本（64 位）。需要安装 [Microsoft Visual C++ Redistributable (x64)](https://aka.ms/vs/17/release/vc_redist.x64.exe)，显卡及驱动需支持 Direct3D 11。网页登录需要 [Microsoft Edge WebView2 Runtime](https://developer.microsoft.com/microsoft-edge/webview2/)，Windows 11 已内置。 |
| Windows 7 | Windows 7 SP1（64 位）请使用单独的 Windows 7 安装包，同样需要 Microsoft Visual C++ Redistributable (x64)。该安装包不支持开播提醒的系统通知和系统分享，视频采用兼容性更好的绘制方式，CPU 占用较高，且尚未在 Windows 7 实机上测试。Windows 7 安装包维持 1.24.0 的功能，后续只修复问题，不再新增功能。编译方法见 [`windows7/README.md`](windows7/README.md)。 |
| Android、Android TV | Android 7.0 或更高版本。 |
| iOS | iOS 15.0 或更高版本。 |
| macOS | macOS 12.0 或更高版本。安装包未经公证，首次打开被拦截时，可在“系统设置 → 隐私与安全性”中点按“仍要打开”。 |
| Linux | x64，Ubuntu 24.04、Debian 13 或同等较新的发行版（需要 libmpv.so.2）。需要安装 libmpv，Ubuntu 和 Debian 可执行 `sudo apt install libmpv-dev mpv`。解压后运行其中的 `simple_live_app`。可选组件有 curl、xdg-utils、wl-clipboard 或 xclip、libsecret-tools、libwebkit2gtk-4.1-0 和中文字体，用途见压缩包中的 README.txt。默认经 X11 运行，如需直接使用 Wayland，请设置环境变量 `SIMPLE_LIVE_WAYLAND=1`。 |

## 参考及引用

本项目以 [Simple Live](https://github.com/xiaoyaocz/dart_simple_live) 为基础，并参考了以下项目。如果这些项目对您有帮助，欢迎为其添加 Star。

[AllLive](https://github.com/xiaoyaocz/AllLive) `上游项目的 C# 版本`

[dart_tars_protocol](https://github.com/xiaoyaocz/dart_tars_protocol.git)

[wbt5/real-url](https://github.com/wbt5/real-url)

[lovelyyoshino/Bilibili-Live-API](https://github.com/lovelyyoshino/Bilibili-Live-API/blob/master/API.WebSocket.md)

[IsoaSFlus/danmaku](https://github.com/IsoaSFlus/danmaku)

[BacooTang/huya-danmu](https://github.com/BacooTang/huya-danmu)

[TarsCloud/Tars](https://github.com/TarsCloud/Tars)

[YunzhiYike/douyin-live](https://github.com/YunzhiYike/douyin-live)

[5ime/Tiktok_Signature](https://github.com/5ime/Tiktok_Signature)

[June6699/dart_simple_live](https://github.com/June6699/dart_simple_live) `斗鱼扫码登录参考了该项目（GPL-3.0）`

[Predidit/Kazumi](https://github.com/Predidit/Kazumi) `iOS 画中画和 Windows 上的 Direct3D 11 视频渲染参考了该项目的实现（GPL-3.0）`

## 声明

本项目是个人自用的修改版。

本项目的所有功能都是基于互联网上公开的资料开发。

本项目不提供网络代理或任何网络访问服务。部分平台在某些地区无法直接访问，需要自行解决网络连接。

本项目仅用于学习交流编程技术，严禁将本项目用于商业目的。如有任何商业行为，均与本项目无关。

如果本项目存在侵犯您的合法权益的情况，请及时与开发者联系，开发者将会及时删除有关内容。

## 许可

本项目依照 GPL-3.0 发布，见 [`LICENSE`](LICENSE)。安装包中的第三方组件及其许可见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。

## 数据兼容

本版本兼容 Simple Live 的观看数据。

## Star History

<a href="https://www.star-history.com/#NishinoAkii/dart_simple_live_N&Date">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=NishinoAkii/dart_simple_live_N&type=Date&theme=dark" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=NishinoAkii/dart_simple_live_N&type=Date" />
   <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=NishinoAkii/dart_simple_live_N&type=Date" />
 </picture>
</a>
