import Cocoa
import FlutterMacOS

@NSApplicationMain
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  /// 程序开着时又从访达、启动台打开了一次：一键静音“静音并最小化”藏起的窗口交给 Dart 显示出来
  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag {
      OpenLinkChannel.shared.showFromReopen()
    }
    return true
  }
}

/// 从外部打开直播间（通道 simple_live/open_link，Dart 端是 lib/services/open_link_service.dart）。
/// 本 App 的链接、拖进窗口的文字交给 Dart（open）；Dart 就绪前收到的先存着，Dart 调用 ready 时取走。
/// 窗口都藏着时又打开了程序，告诉 Dart 显示窗口（show）
final class OpenLinkChannel: NSObject, FlutterAppLifecycleDelegate {
  static let shared = OpenLinkChannel()

  /// 本 App 的 URL Scheme，和 Dart 的 OpenLink.scheme、Info.plist 一致
  static let scheme = "simpleliven"

  private var channel: FlutterMethodChannel?
  private var ready = false
  private var pending: [String] = []

  func attach(registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "simple_live/open_link", binaryMessenger: registrar.messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self, call.method == "ready" else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.ready = true
      result(self.pending)
      self.pending.removeAll()
    }
    self.channel = channel
    registrar.addApplicationDelegate(self)
  }

  /// 系统交来的链接（FlutterAppDelegate 的 application(_:open:) 转来）。
  /// 协议里的 handleOpenURLs: 在 Swift 中的名字是 handleOpen(_:)
  @objc(handleOpenURLs:)
  func handleOpen(_ urls: [URL]) -> Bool {
    var handled = false
    for url in urls where url.scheme?.lowercased() == OpenLinkChannel.scheme {
      receive(url.absoluteString)
      handled = true
    }
    return handled
  }

  /// 拖进窗口的链接、文字（MainFlutterWindow.swift 的 LinkDropView）
  func receiveDropped(_ text: String) {
    receive(text)
  }

  /// 窗口都藏着时又打开了程序：让 Dart 显示窗口（open_link_service.dart 的 show）
  func showFromReopen() {
    if ready, let channel = channel {
      channel.invokeMethod("show", arguments: nil)
    }
  }

  private func receive(_ text: String) {
    if ready, let channel = channel {
      channel.invokeMethod("open", arguments: text)
      return
    }
    pending.append(text)
    if pending.count > 3 {
      pending.removeFirst(pending.count - 3)
    }
  }
}
