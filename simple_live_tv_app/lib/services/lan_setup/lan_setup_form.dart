import 'dart:convert';

import 'package:simple_live_tv_app/app/constant.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/services/lan_setup/lan_setup_tokens.dart';

/// 填写页上要显示的一个直播源登录项
class LanSetupLoginSource {
  final String key;
  final String name;
  final bool loggedIn;
  const LanSetupLoginSource(this.key, this.name, {this.loggedIn = false});
}

/// 填写页预先填好的内容（密码不回填）
class LanSetupPrefill {
  final String webdavUri;
  final String webdavUser;
  final bool hasPassword;
  final String youtubeClientId;
  final List<LanSetupLoginSource> loginSources;

  /// 填过的翻译源；用默认的时为空
  final String translationSource;

  /// 默认的翻译源（填写框里的提示）
  final String defaultTranslationSource;
  const LanSetupPrefill({
    this.webdavUri = "",
    this.webdavUser = "",
    this.hasPassword = false,
    this.youtubeClientId = "",
    this.loginSources = const [],
    this.translationSource = "",
    this.defaultTranslationSource = "",
  });
}

/// 手机提交的内容（只取这次能填的部分，其余忽略）
class LanSetupSubmission {
  final String token;
  final String webdavUri;
  final String webdavUser;
  final String webdavPassword;
  final String youtubeClientId;
  final String youtubeClientSecret;
  final List<String> subscriptions;
  final List<String> sources;

  /// 直播源 key → Cookie
  final Map<String, String> sourceCookies;

  /// 翻译源（翻译清单的地址）；没填为空
  final String translationSource;

  const LanSetupSubmission({
    this.token = "",
    this.webdavUri = "",
    this.webdavUser = "",
    this.webdavPassword = "",
    this.youtubeClientId = "",
    this.youtubeClientSecret = "",
    this.subscriptions = const [],
    this.sources = const [],
    this.sourceCookies = const {},
    this.translationSource = "",
  });

  bool get hasWebdav => webdavUri.isNotEmpty;
  bool get hasYouTube =>
      youtubeClientId.isNotEmpty || youtubeClientSecret.isNotEmpty;

  bool get isEmpty =>
      !hasWebdav &&
      !hasYouTube &&
      subscriptions.isEmpty &&
      sources.isEmpty &&
      sourceCookies.isEmpty &&
      translationSource.isEmpty;

  static const String cookiePrefix = "cookie_";

  /// 解析表单（application/x-www-form-urlencoded）。[scopes] 之外的字段不要
  static LanSetupSubmission parse(String body, Set<LanSetupScope> scopes) {
    var fields = Uri.splitQueryString(body);
    String field(String name) => (fields[name] ?? "").trim();
    List<String> lines(String name) => {
          for (var line in field(name).split(RegExp(r"[\r\n]+")))
            if (line.trim().isNotEmpty) line.trim(),
        }.toList();
    var webdav = scopes.contains(LanSetupScope.webdav);
    var accounts = scopes.contains(LanSetupScope.accounts);
    var live = scopes.contains(LanSetupScope.liveSources);
    var translations = scopes.contains(LanSetupScope.translations);
    return LanSetupSubmission(
      token: field("token"),
      webdavUri: webdav ? field("webdav_uri") : "",
      webdavUser: webdav ? field("webdav_user") : "",
      // 密码前后的空格也算密码
      webdavPassword: webdav ? (fields["webdav_password"] ?? "") : "",
      youtubeClientId: accounts ? field("yt_client_id") : "",
      youtubeClientSecret: accounts ? field("yt_client_secret") : "",
      subscriptions: live ? lines("subscriptions") : const [],
      sources: live ? lines("sources") : const [],
      sourceCookies: live
          ? {
              for (var e in fields.entries)
                if (e.key.startsWith(cookiePrefix) &&
                    e.key.length > cookiePrefix.length &&
                    e.value.trim().isNotEmpty)
                  e.key.substring(cookiePrefix.length): e.value.trim(),
            }
          : const {},
      translationSource: translations ? field("translation_source") : "",
    );
  }
}

/// 手机浏览器打开的填写页：自带样式，不引用外部文件
class LanSetupForm {
  static const HtmlEscape _escape = HtmlEscape();

  static String _e(String text) => _escape.convert(text);

  static const String _title = Constant.kAppName;

  static const String _style = """
*{box-sizing:border-box}
body{margin:0;padding:16px;font-family:system-ui,-apple-system,"PingFang SC","Microsoft YaHei",sans-serif;background:#f4f5f7;color:#222;line-height:1.5}
main{max-width:560px;margin:0 auto}
h1{font-size:22px;margin:4px 0 8px}
.hint{color:#666;font-size:14px;margin:0 0 16px}
fieldset{border:0;background:#fff;border-radius:12px;padding:12px 16px 16px;margin:0 0 16px;box-shadow:0 1px 3px rgba(0,0,0,.08)}
legend{font-weight:600;font-size:17px;padding:0;float:left;width:100%;margin:4px 0 8px}
label{display:block;font-size:14px;color:#444;margin:10px 0 0;clear:both}
input,textarea{display:block;width:100%;margin-top:4px;padding:10px 12px;font-size:16px;border:1px solid #ccd;border-radius:8px;background:#fff;color:#222}
textarea{min-height:72px;resize:vertical;font-family:inherit}
.note{color:#888;font-size:13px;margin:6px 0 0}
button{width:100%;padding:14px;font-size:17px;border:0;border-radius:10px;background:#1677ff;color:#fff}
.ok{color:#127a2a}.err{color:#c62828}
ul{padding-left:20px}
@media (prefers-color-scheme:dark){body{background:#121212;color:#eee}fieldset{background:#1e1e1e}label{color:#bbb}input,textarea{background:#2a2a2a;color:#eee;border-color:#444}.hint,.note{color:#999}}
""";

  /// 页面的语言（电视当前的界面语言）
  static String get _lang => switch (I18n.current.value.code) {
        "zh-Hans" => "zh-CN",
        "zh-Hant" => "zh-TW",
        var code => code,
      };

  static String _page(String title, String body) => """
<!DOCTYPE html>
<html lang="${_e(_lang)}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="referrer" content="no-referrer">
<title>${_e(title)}</title>
<style>$_style</style>
</head>
<body><main>
$body
</main></body>
</html>
""";

  static String _input(
    String label,
    String name, {
    String value = "",
    String type = "text",
    String placeholder = "",
    String autocomplete = "off",
  }) =>
      '<label>${_e(label)}<input name="${_e(name)}" type="$type" '
      'value="${_e(value)}" placeholder="${_e(placeholder)}" '
      'autocomplete="$autocomplete" autocapitalize="off" spellcheck="false">'
      '</label>';

  static String _textarea(String label, String name,
          {String placeholder = ""}) =>
      '<label>${_e(label)}<textarea name="${_e(name)}" '
      'placeholder="${_e(placeholder)}" autocapitalize="off" '
      'spellcheck="false"></textarea></label>';

  /// 填写页
  static String page(LanSetupSession session, LanSetupPrefill prefill) {
    var token = _e(session.token);
    var parts = <String>[
      '<h1>$_title</h1>',
      '<p class="hint">${_e("填好后点提交，电视上会显示结果。只在家庭网络中使用，用完关掉电视上的二维码。".t)}</p>',
      '<form method="post" action="/setup?token=$token" accept-charset="utf-8">',
      '<input type="hidden" name="token" value="$token">',
    ];
    if (session.scopes.contains(LanSetupScope.webdav)) {
      parts.addAll([
        '<fieldset><legend>WebDAV</legend>',
        _input("服务器地址".t, "webdav_uri",
            value: prefill.webdavUri,
            type: "url",
            placeholder: "https://dav.example.com/dav"),
        _input("账号".t, "webdav_user",
            value: prefill.webdavUser, autocomplete: "username"),
        _input("密码".t, "webdav_password",
            type: "password", autocomplete: "current-password"),
        if (prefill.hasPassword)
          '<p class="note">${_e("密码留空则沿用电视上已保存的密码".t)}</p>',
        '</fieldset>',
      ]);
    }
    if (session.scopes.contains(LanSetupScope.accounts)) {
      parts.addAll([
        '<fieldset><legend>${_e("YouTube 授权（可选）".t)}</legend>',
        _input("OAuth 客户端 ID".t, "yt_client_id",
            value: prefill.youtubeClientId),
        _input("OAuth 客户端密钥".t, "yt_client_secret", type: "password"),
        '<p class="note">${_e("填好后可在电视的账号设置里用设备码登录 YouTube".t)}</p>',
        '</fieldset>',
      ]);
    }
    if (session.scopes.contains(LanSetupScope.liveSources)) {
      parts.addAll([
        '<fieldset><legend>${_e("直播源".t)}</legend>',
        _textarea("订阅地址（每行一个）".t, "subscriptions",
            placeholder: "https://…/index.json"),
        _textarea("直播源链接（每行一个，安装前在电视上确认权限）".t, "sources",
            placeholder: "https://…/xxx.live.js"),
        for (var source in prefill.loginSources)
          _textarea(
            source.loggedIn
                ? "{name} 的 Cookie（已登录，填写则替换）".tf({"name": source.name})
                : "{name} 的 Cookie".tf({"name": source.name}),
            "${LanSetupSubmission.cookiePrefix}${source.key}",
            placeholder: "a=1; b=2",
          ),
        '</fieldset>',
      ]);
    }
    if (session.scopes.contains(LanSetupScope.translations)) {
      parts.addAll([
        '<fieldset><legend>${_e("翻译源".t)}</legend>',
        _input("翻译清单的地址".t, "translation_source",
            value: prefill.translationSource,
            type: "url",
            placeholder: prefill.defaultTranslationSource.isEmpty
                ? "https://…/translations.json"
                : prefill.defaultTranslationSource),
        '<p class="note">${_e("留空则不改；恢复默认的翻译源请在电视上操作".t)}</p>',
        '</fieldset>',
      ]);
    }
    parts.addAll([
      '<button type="submit">${_e("提交到电视".t)}</button>',
      '</form>',
    ]);
    return _page(_title, parts.join("\n"));
  }

  /// 提交后的结果页
  static String result(List<String> lines, {required bool ok}) {
    var body = [
      '<h1 class="${ok ? "ok" : "err"}">${_e(ok ? "已提交到电视".t : "没有保存".t)}</h1>',
      '<ul>',
      for (var line in lines) '<li>${_e(line)}</li>',
      '</ul>',
      if (!ok)
        '<p class="hint">${_e("用浏览器的返回键回到上一页修改".t)}</p>'
      else
        '<p class="hint">${_e("可以关掉这个页面了".t)}</p>',
    ].join("\n");
    return _page(_title, body);
  }

  /// 链接无效、过期时的页面
  static String expired() => _page(
        _title,
        '<h1 class="err">${_e("链接已失效".t)}</h1>'
        '<p class="hint">${_e("请在电视上重新打开二维码，再扫码填写".t)}</p>',
      );
}
