import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/app/source_hooks.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/services/app_update/app_update_service.dart';
import 'package:simple_live_tv_app/services/app_update/update_config.dart';
import 'package:simple_live_tv_app/services/app_update/update_settings.dart';
import 'package:simple_live_tv_app/services/lan_setup/lan_setup_form.dart';
import 'package:simple_live_tv_app/services/lan_setup/lan_setup_tokens.dart';
import 'package:simple_live_tv_app/services/live_source_service.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';
import 'package:simple_live_tv_app/services/webdav_addresses.dart';
import 'package:simple_live_tv_app/services/webdav_sync_service.dart';
import 'package:simple_live_tv_app/services/youtube_account_service.dart';

/// 一次提交的结果：给手机看的几行，和电视上还要接着做的（确认权限后安装的直播源）
class LanSetupResult {
  final String token;
  final bool ok;
  final List<String> lines;
  final List<String> pendingSources;
  const LanSetupResult(
    this.token, {
    required this.ok,
    required this.lines,
    this.pendingSources = const [],
  });
}

/// 用手机填写电视上难输入的内容：电视显示二维码（地址带一次性令牌），手机浏览器打开
/// 局域网同步服务（端口 23234）上的 /setup 填写页，提交后电视保存并提示。
/// 明文 HTTP，只在家庭网络中使用
class LanSetupService {
  static LanSetupService instance = LanSetupService();

  @visibleForTesting
  static void reset([LanSetupService? service]) {
    instance._results.close();
    instance = service ?? LanSetupService();
  }

  final LanSetupTokens tokens;
  LanSetupService({LanSetupTokens? tokens})
      : tokens = tokens ?? LanSetupTokens();

  final _results = StreamController<LanSetupResult>.broadcast();

  /// 提交成功后发出，电视上的二维码对话框据此提示并关闭
  Stream<LanSetupResult> get results => _results.stream;

  /// 填写页预先填好的内容（测试里换掉）
  LanSetupPrefill Function(Set<LanSetupScope> scopes) prefill = defaultPrefill;

  /// 保存提交的内容（测试里换掉）
  Future<LanSetupResult> Function(
    LanSetupSubmission submission,
    LanSetupSession session,
  ) apply = defaultApply;

  /// 正在保存的令牌：同一个令牌同时提交两次时只做一次
  final Set<String> _busy = {};

  /// 表单最大长度（Cookie 也就几 KB）
  static const int maxBody = 64 * 1024;

  /// 开始一次填写，返回带令牌的会话
  LanSetupSession open(Set<LanSetupScope> scopes) => tokens.issue(scopes);

  static String urlFor(String ip, int port, LanSetupSession session) =>
      "http://$ip:$port/setup?token=${session.token}";

  void close(LanSetupSession session) => tokens.revoke(session.token);

  shelf.Response _html(String html, {int status = 200}) => shelf.Response(
        status,
        body: html,
        headers: {
          "Content-Type": "text/html; charset=utf-8",
          "Cache-Control": "no-store",
          "X-Frame-Options": "DENY",
        },
        encoding: utf8,
      );

  Future<shelf.Response> handleGet(shelf.Request request) async {
    var session = tokens.check(request.requestedUri.queryParameters["token"]);
    if (session == null) {
      return _html(LanSetupForm.expired(), status: 403);
    }
    return _html(LanSetupForm.page(session, prefill(session.scopes)));
  }

  Future<shelf.Response> handlePost(shelf.Request request) async {
    var session = tokens.check(request.requestedUri.queryParameters["token"]);
    if (session == null) {
      return _html(LanSetupForm.expired(), status: 403);
    }
    var length = request.contentLength;
    if (length != null && length > maxBody) {
      return _html(LanSetupForm.result(["内容太长".t], ok: false), status: 413);
    }
    var body = await request.readAsString(utf8);
    if (body.length > maxBody) {
      return _html(LanSetupForm.result(["内容太长".t], ok: false), status: 413);
    }
    var submission = LanSetupSubmission.parse(body, session.scopes);
    if (submission.token != session.token) {
      return _html(LanSetupForm.expired(), status: 403);
    }
    var errors = validate(submission);
    if (errors.isNotEmpty) {
      return _html(LanSetupForm.result(errors, ok: false));
    }
    if (!_busy.add(session.token)) {
      return _html(
        LanSetupForm.result(["正在保存上一次提交，请稍等".t], ok: false),
        status: 409,
      );
    }
    LanSetupResult result;
    try {
      result = await apply(submission, session);
    } catch (e, stackTrace) {
      Log.e("保存手机填写的内容失败：$e", stackTrace);
      result = LanSetupResult(session.token, ok: false, lines: ["$e"]);
    } finally {
      _busy.remove(session.token);
    }
    // 成功后令牌作废；没保存成时还能改了再提交
    if (result.ok) {
      tokens.revoke(session.token);
      if (!_results.isClosed) {
        _results.add(result);
      }
    }
    return _html(LanSetupForm.result(result.lines, ok: result.ok));
  }

  /// 提交前检查格式，返回问题（空表示没问题）
  static List<String> validate(LanSetupSubmission s) {
    var errors = <String>[];
    if (s.isEmpty) {
      return ["没有填写任何内容".t];
    }
    if (s.webdavUri.isNotEmpty && !WebDavAddressBook.isValidUri(s.webdavUri)) {
      errors.add("WebDAV 地址需以 http:// 或 https:// 开头".t);
    }
    for (var url in [...s.subscriptions, ...s.sources]) {
      if (!LiveSourceService.isFetchableUrl(SourceHooks.normalizeUrl(url))) {
        errors.add("不是 http(s) 地址：{url}".tf({"url": url}));
      }
    }
    if (s.translationSource.isNotEmpty &&
        !isTranslationSourceUrl(s.translationSource)) {
      errors.add("不是 http(s) 地址：{url}".tf({"url": s.translationSource}));
    }
    return errors;
  }

  /// 翻译源的地址：http(s) 地址，或者 SourceHooks 认的其他地址（同手机版）
  static bool isTranslationSourceUrl(String text) {
    var value = SourceHooks.normalizeUrl(text.trim());
    if (value.isEmpty || SourceHooks.isPrivate(value)) {
      return true;
    }
    var uri = Uri.tryParse(value);
    return uri != null &&
        (uri.isScheme("https") || uri.isScheme("http")) &&
        uri.host.isNotEmpty;
  }

  // ---------------------------------------------------------------------
  // 默认的读取和保存
  // ---------------------------------------------------------------------

  static LanSetupPrefill defaultPrefill(Set<LanSetupScope> scopes) {
    var storage = LocalStorageService.instance;
    var live = LiveSourceService.maybeInstance;
    return LanSetupPrefill(
      webdavUri: storage.getValue(LocalStorageService.kWebDAVUri, ""),
      webdavUser: storage.getValue(LocalStorageService.kWebDAVUser, ""),
      hasPassword: storage
          .getValue(LocalStorageService.kWebDAVPassword, "")
          .isNotEmpty,
      youtubeClientId:
          storage.getValue(LocalStorageService.kYouTubeClientId, ""),
      loginSources: [
        if (live != null && live.available.value)
          for (var site in live.loginSites)
            LanSetupLoginSource(
              site.info.key,
              site.info.name,
              loggedIn: live.accounts[site.info.key]?.loggedIn ?? false,
            ),
      ],
      translationSource:
          storage.getValue(UpdateSettings.kTranslationSource, ""),
      defaultTranslationSource:
          (AppUpdateService.maybeInstance?.config ?? UpdateConfig.current)
              .translationSource,
    );
  }

  static Future<LanSetupResult> defaultApply(
    LanSetupSubmission s,
    LanSetupSession session,
  ) async {
    var storage = LocalStorageService.instance;
    var lines = <String>[];
    var saved = false;
    // WebDAV 先连一下，连不上就什么都不保存，手机上改了再提交
    if (s.hasWebdav) {
      var service = WebDavSyncService.instance;
      var password = s.webdavPassword;
      // 密码空着时沿用保存的，只限同一台服务器、同一个账号：
      // 不能把保存的密码发给表单里填的别的地址
      if (password.isEmpty &&
          s.webdavUser == service.user &&
          WebDavAddressBook.keyOf(s.webdavUri) ==
              WebDavAddressBook.keyOf(service.uri)) {
        password = storage.getValue(LocalStorageService.kWebDAVPassword, "");
      }
      if (!await service.saveConfig(s.webdavUri, s.webdavUser, password)) {
        return LanSetupResult(
          session.token,
          ok: false,
          lines: ["连不上这个 WebDAV，请检查地址、账号和密码".t],
        );
      }
      lines.add("WebDAV 已保存，连接正常".t);
      saved = true;
    }
    if (s.hasYouTube) {
      if (s.youtubeClientId.isNotEmpty) {
        await storage.setValue(
            LocalStorageService.kYouTubeClientId, s.youtubeClientId);
      }
      if (s.youtubeClientSecret.isNotEmpty) {
        await storage.setValue(
            LocalStorageService.kYouTubeClientSecret, s.youtubeClientSecret);
      }
      YouTubeAccountService.maybeInstance?.reload();
      lines.add("已保存 YouTube 授权信息".t);
      saved = true;
    }
    if (s.translationSource.isNotEmpty) {
      var url = SourceHooks.normalizeUrl(s.translationSource);
      var settings = AppUpdateService.maybeInstance?.settings;
      if (settings != null) {
        settings.setTranslationSource(url);
      } else {
        await storage.setValue(UpdateSettings.kTranslationSource, url);
      }
      lines.add("已保存翻译源".t);
      saved = true;
    }
    var pending = <String>[];
    var hasLive = s.subscriptions.isNotEmpty ||
        s.sources.isNotEmpty ||
        s.sourceCookies.isNotEmpty;
    var live = LiveSourceService.maybeInstance;
    if (hasLive && (live == null || !live.available.value)) {
      lines.add("电视的直播源功能不可用".t);
    } else if (hasLive) {
      for (var raw in s.subscriptions) {
        var url = SourceHooks.normalizeUrl(raw);
        if (live!.subscriptions.contains(url)) {
          lines.add("已经添加过这个订阅：{url}".tf({"url": url}));
          continue;
        }
        try {
          await live.addSubscription(url);
          lines.add("已添加订阅：{url}".tf({"url": url}));
          saved = true;
        } catch (e) {
          lines.add("添加订阅失败：{url}（{error}）".tf({
            "url": url,
            "error": LiveSourceService.errorText(e),
          }));
        }
      }
      for (var entry in s.sourceCookies.entries) {
        var name = live!.siteOf(entry.key)?.info.name ?? entry.key;
        try {
          var ok = await live.loginSource(entry.key, entry.value);
          lines.add(ok
              ? "{name}：已登录".tf({"name": name})
              : "{name}：Cookie 里没有登录信息".tf({"name": name}));
          saved = saved || ok;
        } catch (e) {
          lines.add("{name}：{error}"
              .tf({"name": name, "error": LiveSourceService.errorText(e)}));
        }
      }
      pending = [for (var url in s.sources) SourceHooks.normalizeUrl(url)];
      if (pending.isNotEmpty) {
        lines.add("{count} 个直播源链接，请在电视上确认权限后安装"
            .tf({"count": pending.length}));
      }
    }
    return LanSetupResult(
      session.token,
      ok: saved || pending.isNotEmpty,
      lines: lines,
      pendingSources: pending,
    );
  }
}
