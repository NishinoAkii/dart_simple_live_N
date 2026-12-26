import 'package:flutter/material.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/widgets/net_image.dart';

/// 平台图标：自带平台用 assets 图片，直播源有网络图标（logoUrl）时用它；
/// 没有图标、加载失败或平台未安装（[site] 为 null）时显示占位图标
class SiteIcon extends StatelessWidget {
  final Site? site;
  final double size;
  const SiteIcon(this.site, {required this.size, super.key});

  Widget _fallback() => SizedBox(
        width: size,
        height: size,
        child: Icon(
          site == null ? Icons.extension_off_outlined : Icons.extension_outlined,
          size: size * 0.9,
          color: Colors.grey,
        ),
      );

  @override
  Widget build(BuildContext context) {
    var url = site?.logoUrl ?? "";
    if (url.startsWith("http")) {
      return NetImage(url, width: size, height: size, fit: BoxFit.contain);
    }
    var logo = site?.logo ?? "";
    if (logo.isEmpty) {
      return _fallback();
    }
    return Image.asset(
      logo,
      width: size,
      height: size,
      errorBuilder: (context, _, __) => _fallback(),
    );
  }
}
