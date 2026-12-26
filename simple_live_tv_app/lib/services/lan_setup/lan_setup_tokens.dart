import 'dart:math';

/// 手机填写页能填的部分
enum LanSetupScope {
  /// WebDAV 地址、账号、密码
  webdav,

  /// 账号类：YouTube 授权用的 Client ID 和 Secret
  accounts,

  /// 直播源：订阅地址、直播源链接、直播源的 Cookie
  liveSources,

  /// 翻译：翻译源（翻译清单的地址）
  translations,
}

/// 一次扫码填写：令牌、能填的部分、到期时间
class LanSetupSession {
  final String token;
  final Set<LanSetupScope> scopes;
  final DateTime expires;
  const LanSetupSession(this.token, this.scopes, this.expires);
}

/// 手机填写页的一次性令牌：随机生成，提交成功后作废，过期（默认 10 分钟）或电视上关掉
/// 二维码时也作废。没有有效令牌的请求一律拒绝
class LanSetupTokens {
  static const Duration ttl = Duration(minutes: 10);

  final DateTime Function() _now;
  final Random _random;
  final Map<String, LanSetupSession> _sessions = {};

  LanSetupTokens({DateTime Function()? now, Random? random})
      : _now = now ?? DateTime.now,
        _random = random ?? Random.secure();

  /// 发一个新令牌（32 位十六进制）
  LanSetupSession issue(Set<LanSetupScope> scopes, {Duration ttl = ttl}) {
    _dropExpired();
    var token = List.generate(
      16,
      (_) => _random.nextInt(256).toRadixString(16).padLeft(2, "0"),
    ).join();
    var session = LanSetupSession(token, Set.of(scopes), _now().add(ttl));
    _sessions[token] = session;
    return session;
  }

  /// 令牌有效时返回这次填写，否则返回 null
  LanSetupSession? check(String? token) {
    _dropExpired();
    if (token == null || token.isEmpty) {
      return null;
    }
    return _sessions[token];
  }

  /// 提交成功后作废；返回作废前是否有效
  bool consume(String token) => check(token) != null && revoke(token);

  /// 作废（电视上关掉二维码时）
  bool revoke(String token) => _sessions.remove(token) != null;

  void revokeAll() => _sessions.clear();

  void _dropExpired() {
    var now = _now();
    _sessions.removeWhere((_, e) => !now.isBefore(e.expires));
  }
}
