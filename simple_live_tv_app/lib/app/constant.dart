import 'package:flutter/material.dart';

class Constant {
  /// 界面上显示的应用名
  static const String kAppName = "Simple Live N TV";

  static const String kUpdateFollow = "UpdateFollow";
  static const String kUpdateHistory = "UpdateHistory";

  static const String kBiliBili = "bilibili";
  static const String kDouyu = "douyu";
  static const String kHuya = "huya";
  static const String kDouyin = "douyin";
  static const String kTwitch = "twitch";
  static const String kKick = "kick";
  static const String kYouTube = "youtube";
}

class HomePageItem {
  final IconData iconData;
  final String title;
  final int index;
  HomePageItem({
    required this.iconData,
    required this.title,
    required this.index,
  });
}
