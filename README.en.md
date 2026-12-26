## THIS APP IS FREE.

[简体中文](README.md) | English

<p align="center">
    <img width="128" src="/assets/logo.png" alt="Simple Live logo">
</p>
<h2 align="center">simple_live_N</h2>

<p align="center">
Simply watch live streams
</p>

simple_live_N is a modified version of [Simple Live](https://github.com/xiaoyaocz/dart_simple_live) by [xiaoyaocz](https://github.com/xiaoyaocz). It is based on upstream version 1.11.7 and released under the GPL-3.0 license. In addition to the upstream features, it adds the following.

![Light mode](/assets/screenshot_light.jpg)

![Dark mode](/assets/screenshot_dark.jpg)

## Main new features

- [Live source subscriptions](https://github.com/NishinoAkii/dart_simple_live_N-sources/blob/main/README.en.md): each platform is added by its own script, which can be updated without reinstalling the app; "Update all" checks and updates every subscribed live source at once.
- Quality and login: you can choose whether quality and stream requests use your logged-in account, which gives access to qualities that require a login; when a platform provides a different quality from the one selected, a notice appears in the chat. YouTube live supports 1440p and 4K.
- Catch-up speed: when the picture falls behind, playback speeds up slightly to return close to real time.
- Kick replays: watch the streamer's past broadcasts and clips in the room's Replays tab, with the chat shown alongside. You can take screenshots, record the screen and export danmaku while watching.
- Sync between devices: follows, watch history, settings and live source subscriptions sync over WebDAV or the LAN, with times converted between time zones.
- Danmaku in picture-in-picture: the floating window on Android and iOS can show danmaku, with its own style settings.
- Multiple windows: up to 6 live rooms at once on desktop; on Windows, video is rendered directly through Direct3D 11 for lower CPU use.
- Keyboard control: on desktop, the arrow keys move the selection, Enter opens it and Space opens its menu; in a live room they also switch the side panel tabs and followed rooms. Esc mutes every window at once and can also hide all windows.
- Interface languages: Simplified Chinese, Traditional Chinese and English built in; [translations](https://github.com/NishinoAkii/dart_simple_live_N-sources/blob/main/README.en.md) such as Japanese and Spanish can be downloaded in the app.
- Android TV: Twitch, Kick, YouTube, WebDAV sync and live source subscriptions; the server and subscription URLs can be filled in from a phone by scanning a QR code on the TV. On TVs that play sound without picture, the app switches to ExoPlayer automatically.

Twitch, Kick, YouTube and other platforms have also been added, as well as a Linux version. See [Releases](https://github.com/NishinoAkii/dart_simple_live_N/releases) for the changes in each version.

![Home](/assets/screenshot_n_home.jpg)

## Supported live platforms

- Huya

- Douyu

- Bilibili Live

- Douyin

- Twitch, Kick and YouTube (hidden on a new install; turn them on in the platform list under "Home settings", or on TV under Settings → Interface → Platform)

- Other platforms through live source subscriptions

## Supported systems

- [x] Android
- [x] iOS
- [x] Windows `BETA`
- [x] macOS `BETA`
- [x] Linux `BETA`
- [x] Android TV `BETA`

## Project structure

- `simple_live_core`: the core library, which fetches stream information and danmaku from each site.
- `simple_live_console`: a console program built on simple_live_core.
- `simple_live_app`: the Flutter app built on the core library.
- `simple_live_tv_app`: the Flutter Android TV app built on the core library.

## Environment

Flutter: `3.50.0`

## Requirements

| System | Requirements |
|---|---|
| Windows | Windows 10 or later (64-bit). Install the [Microsoft Visual C++ Redistributable (x64)](https://aka.ms/vs/17/release/vc_redist.x64.exe); the graphics card and driver must support Direct3D 11. Web logins need the [Microsoft Edge WebView2 Runtime](https://developer.microsoft.com/microsoft-edge/webview2/), which is built into Windows 11. |
| Windows 7 | Windows 7 SP1 (64-bit) uses a separate Windows 7 package, which also needs the Microsoft Visual C++ Redistributable (x64). It has no system notifications for go-live alerts and no system sharing, draws video in a more compatible way that uses more CPU, and has not been tested on a real Windows 7 machine. The Windows 7 package keeps the features of 1.24.0 and only gets bug fixes from now on. Build instructions: [`windows7/README.md`](windows7/README.md) (in Chinese). |
| Android, Android TV | Android 7.0 or later. |
| iOS | iOS 15.0 or later. |
| macOS | macOS 12.0 or later. The package is not notarized; if macOS blocks it on first open, click Open Anyway in System Settings → Privacy & Security. |
| Linux | x64, Ubuntu 24.04, Debian 13 or a similarly recent distribution (needs libmpv.so.2). Install libmpv; on Ubuntu and Debian, run `sudo apt install libmpv-dev mpv`. Unpack the archive and run `simple_live_app`. Optional packages are curl, xdg-utils, wl-clipboard or xclip, libsecret-tools, libwebkit2gtk-4.1-0 and Chinese fonts; README.txt in the archive explains what each is for. The app runs through X11 by default; to run directly on Wayland, set `SIMPLE_LIVE_WAYLAND=1`. |

## References

This project is built on [Simple Live](https://github.com/xiaoyaocz/dart_simple_live) and draws on the projects below. If they are useful to you, please consider starring them.

[AllLive](https://github.com/xiaoyaocz/AllLive) `the C# version of the upstream project`

[dart_tars_protocol](https://github.com/xiaoyaocz/dart_tars_protocol.git)

[wbt5/real-url](https://github.com/wbt5/real-url)

[lovelyyoshino/Bilibili-Live-API](https://github.com/lovelyyoshino/Bilibili-Live-API/blob/master/API.WebSocket.md)

[IsoaSFlus/danmaku](https://github.com/IsoaSFlus/danmaku)

[BacooTang/huya-danmu](https://github.com/BacooTang/huya-danmu)

[TarsCloud/Tars](https://github.com/TarsCloud/Tars)

[YunzhiYike/douyin-live](https://github.com/YunzhiYike/douyin-live)

[5ime/Tiktok_Signature](https://github.com/5ime/Tiktok_Signature)

[June6699/dart_simple_live](https://github.com/June6699/dart_simple_live) `the Douyu QR login is based on its approach (GPL-3.0)`

[Predidit/Kazumi](https://github.com/Predidit/Kazumi) `the iOS picture-in-picture and the Direct3D 11 video rendering on Windows follow its implementation (GPL-3.0)`

## Disclaimer

This is a modified version for personal use.

All features of this project were developed from information publicly available on the internet.

This project does not provide a proxy or any network access. Some platforms cannot be reached directly from some regions; arranging network access is up to you.

This project is intended only for learning and sharing programming techniques. Commercial use is strictly prohibited, and any commercial activity has nothing to do with this project.

If this project infringes your legal rights, please contact the developer, and the content concerned will be removed promptly.

## License

This project is released under GPL-3.0, see [`LICENSE`](LICENSE). The third-party components in the packages and their licenses are listed in [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) (in Chinese).

## Data compatibility

This version is compatible with Simple Live's viewing data.

## Star History

<a href="https://www.star-history.com/#NishinoAkii/dart_simple_live_N&Date">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=NishinoAkii/dart_simple_live_N&type=Date&theme=dark" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=NishinoAkii/dart_simple_live_N&type=Date" />
   <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=NishinoAkii/dart_simple_live_N&type=Date" />
 </picture>
</a>
