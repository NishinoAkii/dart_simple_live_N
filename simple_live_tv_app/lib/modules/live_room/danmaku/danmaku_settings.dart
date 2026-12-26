import 'dart:convert';

import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/app/controller/danmaku_filter_settings.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';

/// 直播间、平台单独设置用：正在看的是哪个平台的哪个直播间
class RoomContext {
  /// 用来区分打开的直播间（离开时按它找）
  final String id;
  final String siteId;
  final String siteName;
  final String roomId;

  /// 菜单里显示的直播间名字（主播名），没有时用房间号
  final String roomLabel;
  const RoomContext({
    required this.id,
    required this.siteId,
    required this.siteName,
    required this.roomId,
    this.roomLabel = "",
  });
}

/// 弹幕、SC 和礼物卡片、聊天栏的设置（手机版有、电视版原来没有的几项），
/// 以及直播间、平台单独设置（和手机版的“本直播间特别设置”一样）。
///
/// 原有的弹幕大小、速度、区域等仍在 AppSettingsController 里；直播间菜单里改它们时
/// 用这里的 setXxx：单独设置打开时只记到直播间或平台名下，否则和设置页一样存全局。
/// 设置页里调的始终是全局
class DanmakuSettings extends GetxController with DanmakuFilterSettings {
  static DanmakuSettings get instance => Get.isRegistered<DanmakuSettings>()
      ? Get.find<DanmakuSettings>()
      : Get.put(DanmakuSettings());

  AppSettingsController get app => AppSettingsController.instance;

  static const int kDefaultFontWeight = 4;
  static const int kDefaultBufferMinRate = 2;

  /// 电视的弹幕大小（按 .w 缩放）只认这个范围，手机同步来的小数值不用
  static const double kMinDanmuSize = 24;
  static const double kMaxDanmuSize = 72;

  @override
  void onInit() {
    load();
    super.onInit();
  }

  void load() {
    var s = LocalStorageService.instance;
    danmuFontWeight.value = s.getValue(
        LocalStorageService.kDanmuFontWeight, kDefaultFontWeight);
    danmuEmoteImage.value =
        s.getValue(LocalStorageService.kDanmuEmoteImage, true);
    // 电视版以前弹幕一直是彩色的，默认开启，升级后不变
    danmuColorful.value = s.getValue(LocalStorageService.kDanmuColorful, true);
    danmuBufferBoost.value =
        s.getValue(LocalStorageService.kDanmuBufferBoost, true);
    danmuBufferMinRate.value = s.getValue(
        LocalStorageService.kDanmuBufferMinRate, kDefaultBufferMinRate);
    danmuGiftFly.value = s.getValue(LocalStorageService.kDanmuGiftFly, true);
    playerShowSuperChat.value =
        s.getValue(LocalStorageService.kPlayerShowSuperChat, true);
    chatShowBadges.value =
        s.getValue(LocalStorageService.kChatShowBadges, false);
    chatNameColor.value = s.getValue(LocalStorageService.kChatNameColor, true);
    chatPanelShow.value =
        s.getValue(LocalStorageService.kChatPanelShow, false);
    loadDanmakuFilterSettings();
  }

  /// 弹幕字重（FontWeight.values 的下标，和手机版一样默认 4）
  final danmuFontWeight = kDefaultFontWeight.obs;
  void setDanmuFontWeight(int e) {
    danmuFontWeight.value = e;
    saveScopedSetting(LocalStorageService.kDanmuFontWeight, e);
  }

  /// 交给弹幕组件的字重：超出 FontWeight.values 的值会出错，限制在范围内
  int get danmakuFontWeight =>
      danmuFontWeight.value.clamp(0, 8);

  /// 弹幕和聊天栏把表情显示为图片，关闭后显示为文字（如“[doge]”）
  final danmuEmoteImage = true.obs;
  void setDanmuEmoteImage(bool e) {
    danmuEmoteImage.value = e;
    saveScopedSetting(LocalStorageService.kDanmuEmoteImage, e);
  }

  /// 视频上的弹幕用平台给的颜色；默认关，全部为白色（和手机版相同）
  final danmuColorful = false.obs;
  void setDanmuColorful(bool e) {
    danmuColorful.value = e;
    saveScopedSetting(LocalStorageService.kDanmuColorful, e);
  }

  /// 弹幕缓冲增强：一阵一阵到的弹幕先攒一会儿再匀速放出（见 DanmakuPacer）
  final danmuBufferBoost = true.obs;
  void setDanmuBufferBoost(bool e) {
    danmuBufferBoost.value = e;
    saveScopedSetting(LocalStorageService.kDanmuBufferBoost, e);
  }

  /// 缓冲增强的起始弹幕量：平均每秒少于这么多条时不缓冲
  final danmuBufferMinRate = kDefaultBufferMinRate.obs;
  void setDanmuBufferMinRate(int e) {
    danmuBufferMinRate.value = e;
    saveScopedSetting(LocalStorageService.kDanmuBufferMinRate, e);
  }

  /// 付费礼物在视频左下角弹出（和 SC 共用位置）
  final danmuGiftFly = true.obs;
  void setDanmuGiftFly(bool e) {
    danmuGiftFly.value = e;
    saveScopedSetting(LocalStorageService.kDanmuGiftFly, e);
  }

  /// 视频左下角显示 SC（斗鱼高能弹幕、虎牙上头条）
  final playerShowSuperChat = true.obs;
  void setPlayerShowSuperChat(bool e) {
    playerShowSuperChat.value = e;
    saveScopedSetting(LocalStorageService.kPlayerShowSuperChat, e);
  }

  /// 聊天栏的名字前面显示粉丝牌、舰长等
  final chatShowBadges = false.obs;
  void setChatShowBadges(bool e) {
    chatShowBadges.value = e;
    saveScopedSetting(LocalStorageService.kChatShowBadges, e);
  }

  /// 聊天栏的用户名用发言人自己的颜色（Twitch、Kick），关掉时为灰色
  final chatNameColor = true.obs;
  void setChatNameColor(bool e) {
    chatNameColor.value = e;
    saveScopedSetting(LocalStorageService.kChatNameColor, e);
  }

  /// 直播间右侧显示聊天栏（不跟单独设置走）
  final chatPanelShow = false.obs;
  void setChatPanelShow(bool e) {
    chatPanelShow.value = e;
    LocalStorageService.instance.setValue(LocalStorageService.kChatPanelShow, e);
  }

  /// 表情图片大小（相对文字）：电视不单独调整
  double get effectiveEmoteScale => 1.0;

  /// 弹幕的实际字号（逻辑像素），表情图片按它解码
  double get danmuSizeMax {
    var size = app.danmuSize.value;
    try {
      return size.w;
    } catch (_) {
      // 测试里没有初始化屏幕适配
      return size;
    }
  }

  // ---------------- 直播间菜单里改原有的几项 ----------------

  void setDanmuSize(double e) => _setApp<double>(
      app.danmuSize, LocalStorageService.kDanmuSize, e, app.setDanmuSize);
  void setDanmuSpeed(double e) => _setApp<double>(
      app.danmuSpeed, LocalStorageService.kDanmuSpeed, e, app.setDanmuSpeed);
  void setDanmuArea(double e) => _setApp<double>(
      app.danmuArea, LocalStorageService.kDanmuArea, e, app.setDanmuArea);
  void setDanmuOpacity(double e) => _setApp<double>(app.danmuOpacity,
      LocalStorageService.kDanmuOpacity, e, app.setDanmuOpacity);
  void setDanmuEnable(bool e) => _setApp<bool>(
      app.danmuEnable, LocalStorageService.kDanmuEnable, e, app.setDanmuEnable);
  void setDanmuTopMargin(double e) => _setApp<double>(app.danmuTopMargin,
      LocalStorageService.kDanmuTopMargin, e, app.setDanmuTopMargin);
  void setDanmuBottomMargin(double e) => _setApp<double>(app.danmuBottomMargin,
      LocalStorageService.kDanmuBottomMargin, e, app.setDanmuBottomMargin);
  void setChatTextSize(double e) => _setApp<double>(app.chatTextSize,
      LocalStorageService.kChatTextSize, e, app.setChatTextSize);
  void setChatTextGap(double e) => _setApp<double>(
      app.chatTextGap, LocalStorageService.kChatTextGap, e, app.setChatTextGap);
  void setChatBubbleStyle(bool e) => _setApp<bool>(app.chatBubbleStyle,
      LocalStorageService.kChatBubbleStyle, e, app.setChatBubbleStyle);

  void _setApp<T extends Object>(
      Rx<T> rx, String field, T value, void Function(T) global) {
    if (_scopedWriteKey == null) {
      global(value);
      return;
    }
    rx.value = value;
    _saveScoped(field, value);
  }

  // ---------------- 直播间、平台单独的设置 ----------------
  //
  // 和手机版一样：在直播间菜单里打开“本直播间单独设置”（或“本平台单独设置”）后，
  // 调的弹幕和聊天栏设置只记到它名下。没调过的项沿用平台的、再沿用全局的。
  // 关掉开关后记下的值还在，再打开就回来；“清除”才删掉

  /// 正在看的直播间、平台的名字，不在直播间时为空
  final specificRoomLabel = "".obs;
  final specificSiteLabel = "".obs;

  /// 这个直播间、这个平台单独设置的开关
  final roomSpecific = false.obs;
  final siteSpecific = false.obs;

  /// 单独设置里已经记下了值（显示“清除”）
  final roomSpecificHasValues = false.obs;
  final siteSpecificHasValues = false.obs;

  /// 可以单独设置的项：存储键 → (当前值, 全局也没有时的默认值)
  late final Map<String, (Rx<dynamic>, Object Function())> _scoped = {
    LocalStorageService.kDanmuSize: (app.danmuSize, () => 40.0),
    LocalStorageService.kDanmuSpeed: (app.danmuSpeed, () => 10.0),
    LocalStorageService.kDanmuArea: (app.danmuArea, () => 0.25),
    LocalStorageService.kDanmuOpacity: (app.danmuOpacity, () => 1.0),
    LocalStorageService.kDanmuStrokeWidth: (app.danmuStrokeWidth, () => 4.0),
    LocalStorageService.kDanmuTopMargin: (app.danmuTopMargin, () => 0.0),
    LocalStorageService.kDanmuBottomMargin: (app.danmuBottomMargin, () => 0.0),
    LocalStorageService.kDanmuEnable: (app.danmuEnable, () => true),
    LocalStorageService.kChatTextSize: (app.chatTextSize, () => 14.0),
    LocalStorageService.kChatTextGap: (app.chatTextGap, () => 4.0),
    LocalStorageService.kChatBubbleStyle: (app.chatBubbleStyle, () => false),
    LocalStorageService.kDanmuFontWeight: (
      danmuFontWeight,
      () => kDefaultFontWeight
    ),
    LocalStorageService.kDanmuEmoteImage: (danmuEmoteImage, () => true),
    LocalStorageService.kDanmuColorful: (danmuColorful, () => true),
    LocalStorageService.kDanmuBufferBoost: (danmuBufferBoost, () => true),
    LocalStorageService.kDanmuBufferMinRate: (
      danmuBufferMinRate,
      () => kDefaultBufferMinRate
    ),
    LocalStorageService.kDanmuGiftFly: (danmuGiftFly, () => true),
    LocalStorageService.kPlayerShowSuperChat: (playerShowSuperChat, () => true),
    LocalStorageService.kChatShowBadges: (chatShowBadges, () => false),
    LocalStorageService.kChatNameColor: (chatNameColor, () => true),
    ...danmakuFilterScoped,
  };

  /// 单独设置里关键词屏蔽的字段名（电视只读，屏蔽词靠同步）
  static const String _shieldField = "ShieldList";

  /// 可以单独设置的项的存储键
  List<String> get scopedSettingKeys => [..._scoped.keys, _shieldField];

  /// 存着的值电视能不能用（手机的弹幕大小比电视小很多）
  static bool usableValue(String field, Object? value) {
    if (field == LocalStorageService.kDanmuSize) {
      return value is num && value >= kMinDanmuSize && value <= kMaxDanmuSize;
    }
    return true;
  }

  final List<RoomContext> _roomContexts = [];

  RoomContext? get _roomContext =>
      _roomContexts.isEmpty ? null : _roomContexts.last;

  /// 正在看的直播间，不在直播间时为 null
  RoomContext? get currentRoomContext => _roomContext;

  /// 直播间那一份的存储键（和手机版相同）
  static String roomSettingsKey(RoomContext context) =>
      "${LocalStorageService.kRoomSettingsPrefix}room:${context.siteId}_${context.roomId}";

  /// 平台那一份的存储键
  static String siteSettingsKey(RoomContext context) =>
      "${LocalStorageService.kRoomSettingsPrefix}site:${context.siteId}";

  /// 进直播间（读到直播间信息）时调用：有单独设置时换成它
  void enterRoomContext(RoomContext context) {
    _roomContexts.removeWhere((e) => e.id == context.id);
    _roomContexts.add(context);
    _applyScoped();
  }

  /// 离开直播间时调用：回到全局设置
  void leaveRoomContext(String id) {
    _roomContexts.removeWhere((e) => e.id == id);
    _applyScoped();
  }

  void setRoomSpecific(bool e) => _setSpecific(
      _roomContext == null ? null : roomSettingsKey(_roomContext!), e);

  void setSiteSpecific(bool e) => _setSpecific(
      _roomContext == null ? null : siteSettingsKey(_roomContext!), e);

  void clearRoomSpecific() => _clearSpecific(
      _roomContext == null ? null : roomSettingsKey(_roomContext!));

  void clearSiteSpecific() => _clearSpecific(
      _roomContext == null ? null : siteSettingsKey(_roomContext!));

  void _setSpecific(String? key, bool enabled) {
    if (key == null) {
      return;
    }
    var profile = _readScoped(key)..["enabled"] = enabled;
    LocalStorageService.instance.setValue(key, json.encode(profile));
    _applyScoped();
  }

  void _clearSpecific(String? key) {
    if (key == null) {
      return;
    }
    LocalStorageService.instance.removeValue(key);
    _applyScoped();
  }

  /// 读一份单独设置，没有或读不了时为空
  static Map<String, dynamic> decodeProfile(String raw) {
    if (raw.isEmpty) {
      return {};
    }
    try {
      var map = json.decode(raw);
      return map is Map ? Map<String, dynamic>.from(map) : {};
    } catch (_) {
      return {};
    }
  }

  Map<String, dynamic> _readScoped(String key) =>
      decodeProfile(LocalStorageService.instance.getValue<String>(key, ""));

  /// 调的设置记到哪一份：直播间开着记到直播间，否则平台开着记到平台，否则全局（null）
  String? get _scopedWriteKey {
    var context = _roomContext;
    if (context == null) {
      return null;
    }
    if (roomSpecific.value) {
      return roomSettingsKey(context);
    }
    if (siteSpecific.value) {
      return siteSettingsKey(context);
    }
    return null;
  }

  @override
  void saveScopedSetting(String field, Object value) =>
      _saveScoped(field, value);

  void _saveScoped(String field, Object value) {
    var key = _scopedWriteKey;
    if (key == null) {
      LocalStorageService.instance.setValue(field, value);
      return;
    }
    var profile = _readScoped(key)..[field] = value;
    LocalStorageService.instance.setValue(key, json.encode(profile));
    if (key.contains("${LocalStorageService.kRoomSettingsPrefix}room:")) {
      roomSpecificHasValues.value = true;
    } else {
      siteSpecificHasValues.value = true;
    }
  }

  /// 两份单独设置里 [field] 的值：直播间的优先，再是平台的；都没有（或没打开）时为 null
  static dynamic pickScoped(
    Map<String, dynamic> room,
    Map<String, dynamic> site,
    String field,
  ) {
    var roomOn = room["enabled"] == true;
    var siteOn = site["enabled"] == true;
    Object? usable(Map<String, dynamic> map) {
      var value = map[field];
      return usableValue(field, value) ? value : null;
    }

    return (roomOn ? usable(room) : null) ?? (siteOn ? usable(site) : null);
  }

  /// 按开关把各项换成直播间的、平台的或全局的（没调过的项依次往后沿用）
  void _applyScoped() {
    var context = _roomContext;
    var room = context == null
        ? <String, dynamic>{}
        : _readScoped(roomSettingsKey(context));
    var site = context == null
        ? <String, dynamic>{}
        : _readScoped(siteSettingsKey(context));
    var storage = LocalStorageService.instance;
    for (var entry in _scoped.entries) {
      var (rx, initial) = entry.value;
      var value = pickScoped(room, site, entry.key) ??
          storage.getValue<dynamic>(entry.key, null);
      var current = rx.value;
      if (current is double) {
        rx.value = value is num ? value.toDouble() : initial();
      } else if (current is int) {
        rx.value = value is num ? value.toInt() : initial();
      } else if (current is bool) {
        rx.value = value is bool ? value : initial();
      }
    }
    var shield = pickScoped(room, site, _shieldField);
    app.shieldList.assignAll(
      shield is List
          ? shield.map((e) => e.toString())
          : storage.shieldBox.values.whereType<String>(),
    );
    roomSpecific.value = room["enabled"] == true;
    siteSpecific.value = site["enabled"] == true;
    roomSpecificHasValues.value = room.keys.any((k) => k != "enabled");
    siteSpecificHasValues.value = site.keys.any((k) => k != "enabled");
    specificRoomLabel.value = context == null
        ? ""
        : (context.roomLabel.isEmpty ? context.roomId : context.roomLabel);
    specificSiteLabel.value = context?.siteName ?? "";
  }
}
