import Carbon.HIToolbox
import Cocoa
import FlutterMacOS
import Security

class MainFlutterWindow: NSWindow {
  private var screenCapture: ScreenCaptureChannel?
  private var shortcuts: DesktopShortcutsChannel?
  private var multiInstance: FlutterMethodChannel?

  /// 多开的副窗口（启动参数里有 --sl-secondary，见 lib/app/multi_window/window_args.dart）
  static let isSecondary = CommandLine.arguments.contains("--sl-secondary")

  override func awakeFromNib() {
    // macOS 默认不把启动参数交给 Dart：多开的副窗口要读自己的参数（--sl-*）。
    // 别的参数（调试时 Xcode 加的 -NS… 这些）不交
    let project = FlutterDartProject()
    project.dartEntrypointArguments = CommandLine.arguments.dropFirst().filter { $0.hasPrefix("--sl-") }
    let flutterViewController = FlutterViewController(project: project)
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    let messenger = flutterViewController.engine.binaryMessenger
    NativeHttp.register(messenger: messenger)
    // 录屏、复制截图（ScreenCapture.swift）
    screenCapture = ScreenCaptureChannel(messenger: messenger, window: self)
    // 从外部打开直播间：本 App 的链接（AppDelegate.swift 的 OpenLinkChannel）
    OpenLinkChannel.shared.attach(registrar: flutterViewController.registrar(forPlugin: "OpenLink"))
    // 一键静音：全局热键、藏起时程序坞里也不显示
    shortcuts = DesktopShortcutsChannel(messenger: messenger)
    // 多开：每个窗口另开一个本程序的实例
    multiInstance = MultiInstance.register(messenger: messenger)
    // 设备密钥放在钥匙串里（lib/services/device_secrets.dart）
    DeviceKeyChannel.register(messenger: messenger)
    // 自己选的文件夹重新打开程序后还能写（lib/app/folder_access.dart）
    FolderBookmarks.register(messenger: messenger)
    // 把链接拖进窗口打开（和 Windows 一样只在主窗口）
    if !MainFlutterWindow.isSecondary {
      let drop = LinkDropView(frame: flutterViewController.view.bounds)
      drop.autoresizingMask = [.width, .height]
      flutterViewController.view.addSubview(drop)
    }

    super.awakeFromNib()
  }
}

/// 盖在 Flutter 画面上的一层，只接拖进来的链接、文字；点击、滚动照样落到画面上（hitTest 返回 nil）。
/// 收到的交给 Dart（OpenLinkChannel 的 open），认不出时 Dart 会提示
final class LinkDropView: NSView {
  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    registerForDraggedTypes([.URL, .string])
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    registerForDraggedTypes([.URL, .string])
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    return nil
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    return LinkDropView.text(of: sender.draggingPasteboard) == nil ? [] : .copy
  }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    guard let text = LinkDropView.text(of: sender.draggingPasteboard) else {
      return false
    }
    OpenLinkChannel.shared.receiveDropped(text)
    return true
  }

  /// 网页链接（不要本机文件），没有时用文字
  static func text(of pasteboard: NSPasteboard) -> String? {
    if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] {
      let web = urls.filter { !$0.isFileURL }.map { $0.absoluteString }
      if !web.isEmpty {
        return web.joined(separator: "\n")
      }
    }
    if let text = pasteboard.string(forType: .string),
       !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
       text.count <= 32 * 1024 {
      return text
    }
    return nil
  }
}

/// 通道 simple_live/desktop_shortcuts（Dart 端 lib/app/desktop_shortcuts.dart）：
/// - registerHotKey {vk: macOS 键盘码 kVK_*}：一键静音藏起窗口后的全局热键（Carbon，
///   不用辅助功能权限），按下时回 hotKey；unregisterHotKey 取消；
/// - setDockHidden {hidden}：藏起时程序坞、切换程序里都不显示（换成 accessory），显示时换回；
/// - setCapture：Windows 用来断开输入法，这里不用做什么
final class DesktopShortcutsChannel {
  private let channel: FlutterMethodChannel
  private var hotKeyRef: EventHotKeyRef?
  private var handlerRef: EventHandlerRef?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "simple_live/desktop_shortcuts", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterMethodNotImplemented)
        return
      }
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "registerHotKey":
        let code = (args?["vk"] as? NSNumber)?.uint32Value
        result(code.map { self.register(keyCode: $0) } ?? false)
      case "unregisterHotKey":
        self.unregister()
        result(nil)
      case "setDockHidden":
        let hidden = (args?["hidden"] as? Bool) ?? false
        NSApp.setActivationPolicy(hidden ? .accessory : .regular)
        if !hidden {
          NSApp.activate(ignoringOtherApps: true)
        }
        result(nil)
      case "setCapture":
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func register(keyCode: UInt32) -> Bool {
    unregister()
    if handlerRef == nil {
      var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                               eventKind: UInt32(kEventHotKeyPressed))
      let me = Unmanaged.passUnretained(self).toOpaque()
      let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
        guard let userData = userData else {
          return OSStatus(eventNotHandledErr)
        }
        let target = Unmanaged<DesktopShortcutsChannel>.fromOpaque(userData).takeUnretainedValue()
        DispatchQueue.main.async {
          target.channel.invokeMethod("hotKey", arguments: nil)
        }
        return OSStatus(noErr)
      }, 1, &spec, me, &handlerRef)
      if status != OSStatus(noErr) {
        handlerRef = nil
        return false
      }
    }
    // 'SLQM'
    let id = EventHotKeyID(signature: OSType(0x534C_514D), id: 1)
    let status = RegisterEventHotKey(keyCode, 0, id, GetApplicationEventTarget(), 0, &hotKeyRef)
    if status != OSStatus(noErr) {
      hotKeyRef = nil
      return false
    }
    return hotKeyRef != nil
  }

  private func unregister() {
    if let ref = hotKeyRef {
      UnregisterEventHotKey(ref)
      hotKeyRef = nil
    }
  }
}

/// 通道 simple_live/multi_instance（Dart 端 lib/app/multi_window/secondary_process.dart）：
/// 多开的副窗口是本程序的另一个实例。App 开着沙盒，不能把自己当子进程启动，
/// 所以交给系统（NSWorkspace，createsNewApplicationInstance）另开一个，带上启动参数。
/// - launch {args} → 进程号；
/// - waitPid {pid}：那个实例退出时返回；
/// - killPid {pid}：结束它（只结束本程序的实例）；
/// - isRunning {pid}：还在不在
enum MultiInstance {
  private static var waiters: [pid_t: [FlutterResult]] = [:]
  private static var observer: NSObjectProtocol?
  private static var poll: Timer?

  static func register(messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
    let channel = FlutterMethodChannel(name: "simple_live/multi_instance", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any]
      let pid = (args?["pid"] as? NSNumber)?.int32Value ?? 0
      switch call.method {
      case "launch":
        MultiInstance.launch(arguments: args?["args"] as? [String] ?? [], result: result)
      case "waitPid":
        MultiInstance.wait(pid: pid, result: result)
      case "killPid":
        guard let app = MultiInstance.running(pid) else {
          result(false)
          return
        }
        result(app.forceTerminate())
      case "isRunning":
        result(MultiInstance.running(pid) != nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    return channel
  }

  /// 还在运行的本程序实例
  static func running(_ pid: pid_t) -> NSRunningApplication? {
    guard pid > 0,
          let app = NSRunningApplication(processIdentifier: pid),
          !app.isTerminated,
          app.bundleIdentifier == Bundle.main.bundleIdentifier else {
      return nil
    }
    return app
  }

  private static func launch(arguments: [String], result: @escaping FlutterResult) {
    let config = NSWorkspace.OpenConfiguration()
    config.createsNewApplicationInstance = true
    config.arguments = arguments
    config.activates = true
    config.addsToRecentItems = false
    NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { app, error in
      DispatchQueue.main.async {
        if let app = app {
          result(Int(app.processIdentifier))
        } else {
          result(FlutterError(code: "LAUNCH_FAILED",
                              message: error?.localizedDescription ?? "launch failed",
                              details: nil))
        }
      }
    }
  }

  private static func wait(pid: pid_t, result: @escaping FlutterResult) {
    if running(pid) == nil {
      result(nil)
      return
    }
    waiters[pid, default: []].append(result)
    if observer == nil {
      observer = NSWorkspace.shared.notificationCenter.addObserver(
        forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
      ) { note in
        if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
          MultiInstance.finish(app.processIdentifier)
        }
      }
    }
    // 通知没来时（比如被强制结束）也能发现：每 2 秒看一下
    if poll == nil {
      poll = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
        for pid in Array(MultiInstance.waiters.keys) where MultiInstance.running(pid) == nil {
          MultiInstance.finish(pid)
        }
        if MultiInstance.waiters.isEmpty {
          MultiInstance.poll?.invalidate()
          MultiInstance.poll = nil
        }
      }
    }
  }

  private static func finish(_ pid: pid_t) {
    if let list = waiters.removeValue(forKey: pid) {
      list.forEach { $0(nil) }
    }
  }
}

/// 通道 simple_live/device_key：设备密钥存在登录钥匙串里（read/write/delete {id}，密钥是 Base64）。
/// App 是临时签名，每个版本的签名都不一样，只信任本 App 时每次更新后系统都会弹窗问能不能读，
/// 所以读的权限给所有程序、不弹窗（和 security add-generic-password -A 一样）。
/// 和 Windows 的 DPAPI 一样绑定当前用户的登录钥匙串：拷走数据文件夹解不开
enum DeviceKeyChannel {
  private static let service = "Simple Live N device key"

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "simple_live/device_key", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any]
      guard let id = args?["id"] as? String, !id.isEmpty else {
        result(FlutterMethodNotImplemented)
        return
      }
      switch call.method {
      case "read":
        result(read(id))
      case "write":
        guard let key = args?["key"] as? String else {
          result(false)
          return
        }
        result(write(id, key))
      case "delete":
        delete(id)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func read(_ id: String) -> String? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: id,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var out: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
          let data = out as? Data else {
      return nil
    }
    return String(data: data, encoding: .utf8)
  }

  private static func write(_ id: String, _ key: String) -> Bool {
    // 设不了“所有程序都能读”时不存：只信任本 App 的话更新后会弹窗
    guard let access = anyAppAccess() else {
      return false
    }
    delete(id)
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: id,
      kSecAttrLabel as String: service,
      kSecValueData as String: Data(key.utf8),
      kSecAttrAccess as String: access,
    ]
    return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
  }

  private static func delete(_ id: String) {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: id,
    ]
    SecItemDelete(query as CFDictionary)
  }

  /// 读（解密）的权限不限程序
  private static func anyAppAccess() -> SecAccess? {
    var access: SecAccess?
    guard SecAccessCreate(service as CFString, nil, &access) == errSecSuccess,
          let created = access else {
      return nil
    }
    guard let acls = SecAccessCopyMatchingACLList(created, kSecACLAuthorizationDecrypt) as? [SecACL],
          !acls.isEmpty else {
      return nil
    }
    for acl in acls {
      // 程序列表为 nil：任何程序
      if SecACLSetContents(acl, nil, service as CFString, []) != errSecSuccess {
        return nil
      }
    }
    return created
  }
}

/// 通道 simple_live/bookmarks：自己选的文件夹的安全书签（要 files.bookmarks.app-scope 权限）。
/// - create {path} → 书签（Base64）：刚在选择面板里选的，这次打开时有权限，存下来；
/// - open {bookmark} → {ok, path, bookmark}：重新打开程序后按书签拿回权限，一直用到退出；
///   书签旧了时 bookmark 是新的
enum FolderBookmarks {
  /// 拿到权限的文件夹，退出前一直开着
  private static var opened: [URL] = []

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "simple_live/bookmarks", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "create":
        guard let path = args?["path"] as? String, !path.isEmpty else {
          result(nil)
          return
        }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        let data = try? url.bookmarkData(options: [.withSecurityScope],
                                         includingResourceValuesForKeys: nil, relativeTo: nil)
        result(data?.base64EncodedString())
      case "open":
        guard let text = args?["bookmark"] as? String,
              let data = Data(base64Encoded: text) else {
          result(nil)
          return
        }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope],
                                 relativeTo: nil, bookmarkDataIsStale: &stale) else {
          result(nil)
          return
        }
        let ok = url.startAccessingSecurityScopedResource()
        if ok {
          opened.append(url)
        }
        var fresh = text
        if stale, let renewed = try? url.bookmarkData(options: [.withSecurityScope],
                                                      includingResourceValuesForKeys: nil, relativeTo: nil) {
          fresh = renewed.base64EncodedString()
        }
        result(["ok": ok, "path": url.path, "bookmark": fresh])
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

/// 系统网络栈请求：Kick 会按 TLS 指纹拦截 Dart 自带的 HTTP 客户端
enum NativeHttp {
  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "simple_live/native_http", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "request",
            let args = call.arguments as? [String: Any],
            let urlString = args["url"] as? String,
            let url = URL(string: urlString) else {
        result(FlutterMethodNotImplemented)
        return
      }
      var request = URLRequest(url: url, timeoutInterval: 20)
      // 不用系统的 Cookie 存储：要带的 Cookie 由 Dart 写在请求头里。否则登录后的请求存下的
      // Cookie 会被自动带到别的请求上（取直播间、播放地址要能按游客发），还会盖掉请求头里写的
      request.httpShouldHandleCookies = false
      request.httpMethod = args["method"] as? String ?? "GET"
      (args["headers"] as? [String: String])?.forEach { key, value in
        request.setValue(value, forHTTPHeaderField: key)
      }
      if let body = args["body"] as? String {
        request.httpBody = body.data(using: .utf8)
      }
      URLSession.shared.dataTask(with: request) { data, response, error in
        DispatchQueue.main.async {
          if let error = error {
            result(FlutterError(code: "HTTP_ERROR", message: error.localizedDescription, details: nil))
            return
          }
          let status = (response as? HTTPURLResponse)?.statusCode ?? 0
          let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
          result(["status": status, "body": text])
        }
      }.resume()
    }
  }
}
