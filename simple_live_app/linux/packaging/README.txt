Simple Live N（Linux x64）

运行
  解压后运行文件夹里的 simple_live_app。首次运行时会在应用菜单中添加启动器，
  之后可从应用菜单打开，也可直接打开 Simple Live N 的分享链接。

需要的系统组件（Ubuntu / Debian 包名）
  libmpv2                 播放视频，必需。Ubuntu 24.04、Debian 13 及更新的系统提供
  curl                    Kick 等平台的请求
  xdg-utils               打开链接和文件夹
  wl-clipboard 或 xclip   将截图复制到剪贴板
  libsecret-tools         将设备密钥存入系统钥匙串；未安装时存放在数据目录
  libwebkit2gtk-4.1-0     网页登录；未安装时不显示网页登录
  fonts-noto-cjk          中文字体

  Fedora：mpv-libs curl xdg-utils wl-clipboard libsecret webkit2gtk4.1 google-noto-sans-cjk-fonts
  Arch：mpv curl xdg-utils wl-clipboard libsecret webkit2gtk-4.1 noto-fonts-cjk

说明
  - 默认经 X11 运行（Wayland 桌面下为 XWayland），全局快捷键依赖 X11。
    如需直接使用 Wayland，请在启动前设置环境变量 SIMPLE_LIVE_WAYLAND=1。
  - 程序内更新会将旧版本保留在同级的“文件夹名.previous”中，可在“检查更新”页换回。
  - 双显卡电脑可在“电脑端设置”中选择显卡，重启应用后生效。

----

Simple Live N (Linux x64)

Running
  Unpack the archive and run simple_live_app in the folder. On first start the app adds
  a launcher to the application menu. After that you can open it from the menu, and
  Simple Live N share links open in it.

System packages (Ubuntu / Debian names)
  libmpv2                 video playback, required; available on Ubuntu 24.04, Debian 13 and later
  curl                    requests to Kick and some other platforms
  xdg-utils               opening links and folders
  wl-clipboard or xclip   copying screenshots to the clipboard
  libsecret-tools         keeps the device key in the system keyring; without it the key
                          stays in the data folder
  libwebkit2gtk-4.1-0     web login; without it web login is not offered
  fonts-noto-cjk          Chinese fonts

  Fedora: mpv-libs curl xdg-utils wl-clipboard libsecret webkit2gtk4.1 google-noto-sans-cjk-fonts
  Arch: mpv curl xdg-utils wl-clipboard libsecret webkit2gtk-4.1 noto-fonts-cjk

Notes
  - The app runs through X11 by default (XWayland on a Wayland desktop); global shortcuts
    depend on it. To run directly on Wayland, set the environment variable
    SIMPLE_LIVE_WAYLAND=1 before starting the app.
  - An in-app update keeps the old version next to the app folder as "<folder name>.previous".
    You can switch back to it on the Check for updates page.
  - On a computer with two graphics cards, choose one in Desktop settings. The choice applies
    after the app restarts.
