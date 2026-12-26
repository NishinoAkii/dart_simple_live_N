import 'package:extended_image/extended_image.dart';
import 'package:flutter/material.dart';
import 'package:simple_live_tv_app/modules/live_room/danmaku/danmaku_settings.dart';
import 'package:simple_live_tv_app/services/danmaku_emotes.dart';
import 'package:simple_live_core/simple_live_core.dart';

/// 聊天栏、SC 里的表情图片（手机版 widgets/emote_text.dart 的电视版）。
///
/// 行内表情约一行高（字号的 1.4 倍，平台标明的大表情 2.6 倍），
/// 整条的大表情（表情包弹幕、付费贴纸）约三行高。
/// 关闭了“表情图片”或平台没有给出图片时显示文字。电视上只显示第一帧

/// 是否显示表情图片
bool get emoteImagesEnabled => DanmakuSettings.instance.danmuEmoteImage.value;

/// 消息正文：表情显示为图片（WidgetSpan），其余是文字
InlineSpan emoteTextSpan(
  String text,
  List<LiveEmote>? emotes, {
  required double fontSize,
  TextStyle? style,
}) {
  if (emotes == null || emotes.isEmpty || !emoteImagesEnabled) {
    return TextSpan(text: text, style: style);
  }
  var parts = splitLiveEmotes(text, emotes);
  if (!parts.any((e) => e.isEmote)) {
    return TextSpan(text: text, style: style);
  }
  var fallback = (style ?? const TextStyle()).copyWith(fontSize: fontSize);
  return TextSpan(
    style: style,
    children: [
      for (var part in parts)
        if (part.isEmote)
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: EmoteImage(
              part.emote!,
              height: fontSize * (part.emote!.height >= 36 ? 2.6 : 1.4),
              fallbackStyle: fallback,
            ),
          )
        else
          TextSpan(text: part.text),
    ],
  );
}

/// 整条消息是一张大表情时的图片（WidgetSpan），关闭了表情图片时为 null
WidgetSpan? emoteStickerSpan(
  LiveEmote? sticker, {
  required double fontSize,
  TextStyle? style,
}) {
  if (sticker == null || !emoteImagesEnabled) {
    return null;
  }
  return WidgetSpan(
    alignment: PlaceholderAlignment.middle,
    child: EmoteImage(
      sticker,
      height: fontSize * 3,
      maxWidth: fontSize * 12,
      fallbackStyle: (style ?? const TextStyle()).copyWith(fontSize: fontSize),
    ),
  );
}

/// 一张表情图片：加载中按图片大小留出位置，失败时显示表情的文字
class EmoteImage extends StatelessWidget {
  final LiveEmote emote;

  /// 显示高度；平台给出了宽高时按比例算出宽度，超过 [maxWidth] 时整体缩小
  final double height;
  final double? maxWidth;
  final TextStyle? fallbackStyle;

  const EmoteImage(
    this.emote, {
    required this.height,
    this.maxWidth,
    this.fallbackStyle,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    var ratio = emote.aspectRatio;
    var h = height;
    double? w = ratio == null ? null : h * ratio;
    var limit = maxWidth;
    if (w != null && limit != null && w > limit) {
      w = limit;
      h = limit / ratio!;
    }
    var dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2;
    // 只显示第一帧（和视频弹幕一样），动图一直在播很占电视的 CPU 和内存
    var url = DanmakuEmotes.frameUrl(emote);
    return ExtendedImage.network(
      url,
      cacheKey: url == emote.url ? emoteCacheKey(emote) : null,
      width: w,
      height: h,
      fit: BoxFit.contain,
      cacheHeight: (height * dpr).ceil(),
      loadStateChanged: (state) {
        switch (state.extendedImageLoadState) {
          case LoadState.loading:
            return SizedBox(width: w ?? h, height: h);
          case LoadState.failed:
            return Text(emote.text, style: fallbackStyle);
          case LoadState.completed:
            // 按图片实际的比例算宽度，不然图片两侧会留出空白
            var image = state.extendedImageInfo?.image;
            if (image == null || image.width == 0 || image.height == 0) {
              return null;
            }
            var real = image.width / image.height;
            var rh = height;
            var rw = rh * real;
            if (limit != null && rw > limit) {
              rw = limit;
              rh = limit / real;
            }
            return ExtendedRawImage(
              image: image,
              width: rw,
              height: rh,
              fit: BoxFit.contain,
            );
        }
      },
    );
  }
}
