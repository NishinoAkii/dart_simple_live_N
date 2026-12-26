import 'dart:math';

// 无缝换线路。一档清晰度的几条线路（地址）作为一个播放列表交给 mpv；
// 一条打不开时 mpv 报“Failed to open <地址>.”，自己接着播列表里的下一条
// （最后一条打不开时停下）。这里不走断流重连，直接换到下一条还没试过的：
// - LineRound：这一次打开里哪几条打不开、现在这条播起来没有；
// - LineMemory：这个直播间里哪条播起来过、哪几条打不开，断流重连按它选线路。
// 线路按在列表里的位置认：地址里的签名每次取都不一样，列表的顺序不变

/// 播放出错以后怎么办（[LineRound.onError]）
enum LineAction {
  /// 照原来的断流重连
  recover,

  /// 这条还没播起来：等一下 mpv 报不报打不开，没报再重连
  wait,

  /// 已经换过的那条又报了一次，不管
  ignore,

  /// 换到下一条，mpv 自己会接着播它
  next,

  /// 换到前面还没试过的一条：mpv 已经停下，要跳过去
  jump,
}

class LineVerdict {
  const LineVerdict(this.action, {this.from = -1, this.to = -1});

  final LineAction action;

  /// 打不开的那条（不是打不开时为 -1）
  final int from;

  /// 换到的那条（[LineAction.next]、[LineAction.jump]）
  final int to;
}

/// 一次打开（打开播放列表、在列表里换线路）里各条线路的情况。
/// 每条只试一次，都打不开时交给断流重连（它会重新取地址）
class LineRound {
  List<String> _addresses = const [];
  int _current = -1;

  /// 这次打不开的，按出错的先后
  final Set<int> _failed = <int>{};

  /// 已经在聊天区说过的几条
  int _told = 0;

  /// 开始以后见过“在缓冲”：打开时 media_kit 先报一次“没在缓冲”，那不算播起来
  bool _sawBuffering = false;
  bool _started = false;

  /// 现在播（或正在打开）的那条
  int get current => _current;

  /// 现在这条播起来了
  bool get started => _started;

  /// 打开了 [addresses]（交给播放器的地址，和 mpv 报错时写的一样），从第 [start] 条开始。
  /// 在同一个列表里换线路也用它
  void open(List<String> addresses, int start) {
    _addresses = List.of(addresses);
    _failed.clear();
    _told = 0;
    _current = start;
    _sawBuffering = false;
    _started = false;
  }

  /// 不再管原来的列表（暂停、刷新、换直播间、换线路之前）
  void reset() => open(const [], -1);

  /// 播放器报缓冲（true）、在播（false）。返回 true：现在这条刚播起来
  bool onBuffering(bool buffering) {
    if (buffering) {
      _sawBuffering = true;
      return false;
    }
    if (!_sawBuffering || _started || _current < 0) {
      return false;
    }
    _started = true;
    return true;
  }

  /// 刚播起来的这条之前、这次打开里打不开的几条（每条只给一次，聊天区说一句用）
  List<int> takeSkipped() {
    var list = _failed.skip(_told).toList();
    _told = _failed.length;
    return list;
  }

  /// mpv 报错的原文里打不开的地址：“Failed to open <地址>.”；不是这句时为 null
  static String? failedAddress(String error) {
    const head = "Failed to open ";
    var text = error.trim();
    if (!text.startsWith(head) || !text.endsWith(".")) {
      return null;
    }
    var address = text.substring(head.length, text.length - 1);
    return address.isEmpty ? null : address;
  }

  /// 播放器报错 [error]
  LineVerdict onError(String error) {
    if (_started) {
      // 播起来以后断的：照原来重连（斗鱼等平台的地址只能用一次，要重新取）
      return const LineVerdict(LineAction.recover);
    }
    var address = failedAddress(error);
    var line = address == null ? -1 : _addresses.indexOf(address);
    if (line < 0) {
      // 连不上、域名解析失败时 mpv 先报一句 tcp 的错，随后报“打不开”：
      // 还有别的线路可换时等它一下。别的地址打不开（旧列表的）照原来重连
      if (address == null && _nextAfter(_current) >= 0) {
        return const LineVerdict(LineAction.wait);
      }
      return const LineVerdict(LineAction.recover);
    }
    if (_failed.contains(line)) {
      return LineVerdict(LineAction.ignore, from: line);
    }
    _failed.add(line);
    var to = _nextAfter(line);
    if (to < 0) {
      // 都打不开
      return LineVerdict(LineAction.recover, from: line);
    }
    _current = to;
    _started = false;
    return LineVerdict(
      to == line + 1 ? LineAction.next : LineAction.jump,
      from: line,
      to: to,
    );
  }

  /// [line] 之后（到末尾再从头）这次还没打不开过的一条，没有时为 -1
  int _nextAfter(int line) {
    var count = _addresses.length;
    if (line < 0 || line >= count) {
      return -1;
    }
    for (var k = 1; k < count; k++) {
      var i = (line + k) % count;
      if (!_failed.contains(i)) {
        return i;
      }
    }
    return -1;
  }
}

/// 这个直播间（这一档清晰度）里各条线路的情况。断流重连从上次播起来的那条开始，
/// 依次换别的，打不开过的排在最后。手动刷新、自己换清晰度、手动换线路、换直播间时忘掉
class LineMemory {
  String _key = "";
  int? _lastPlayed;
  final Set<int> _bad = <int>{};

  /// 上次播起来的那条
  int? get lastPlayed => _lastPlayed;

  /// 打不开过的几条
  Set<int> get bad => Set.unmodifiable(_bad);

  /// 记的是 [key]（平台|房间|清晰度）的；原来记的是别的时先忘掉
  void useFor(String key) {
    if (key != _key) {
      clear();
      _key = key;
    }
  }

  void clear() {
    _key = "";
    _lastPlayed = null;
    _bad.clear();
  }

  void played(int line) {
    _lastPlayed = line;
    _bad.remove(line);
  }

  void failed(int line) {
    _bad.add(line);
    if (_lastPlayed == line) {
      _lastPlayed = null;
    }
  }

  /// [count] 条线路按什么顺序试：上次播起来的那条开始依次往后（到末尾再从头），
  /// 打不开过的排在最后。什么都不知道时是 0、1、2…
  List<int> order(int count) {
    var last = _lastPlayed;
    var start = last != null && last < count ? last : 0;
    var good = <int>[];
    var bad = <int>[];
    for (var k = 0; k < count; k++) {
      var i = (start + k) % count;
      (_bad.contains(i) ? bad : good).add(i);
    }
    return [...good, ...bad];
  }

  /// 第 [attempt] 次断流重连用哪条（从 1 算）
  int pick(int attempt, int count) {
    var list = order(count);
    if (list.isEmpty) {
      return 0;
    }
    return list[(max(attempt, 1) - 1) % list.length];
  }
}
