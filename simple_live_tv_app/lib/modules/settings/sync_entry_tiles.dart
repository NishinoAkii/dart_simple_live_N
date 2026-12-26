import 'package:flutter/material.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/settings/live_source/live_source_page.dart';
import 'package:simple_live_tv_app/modules/sync/remote_sync/webdav/webdav_page.dart';
import 'package:simple_live_tv_app/services/live_source_service.dart';
import 'package:simple_live_tv_app/services/webdav_sync_service.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_list_tile.dart';

/// 设置页里 WebDAV 同步和直播源两个入口
class SyncEntryTiles extends StatefulWidget {
  const SyncEntryTiles({super.key});

  @override
  State<SyncEntryTiles> createState() => _SyncEntryTilesState();
}

class _SyncEntryTilesState extends State<SyncEntryTiles> {
  final _webdavNode = AppFocusNode();
  final _liveSourceNode = AppFocusNode();

  @override
  void dispose() {
    _webdavNode.dispose();
    _liveSourceNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        if (WebDavSyncService.registered) ...[
          AppStyle.vGap24,
          HighlightListTile(
            focusNode: _webdavNode,
            leading: const Icon(Icons.cloud_sync_outlined),
            title: "WebDAV 同步".t,
            subtitle: "和手机互相同步关注、观看记录、账号".t,
            onTap: () {
              WebDavPage.open();
            },
          ),
        ],
        if (LiveSourceService.registered) ...[
          AppStyle.vGap24,
          HighlightListTile(
            focusNode: _liveSourceNode,
            leading: const Icon(Icons.extension_outlined),
            title: "直播源".t,
            subtitle: "更新、删除直播源，用手机添加订阅".t,
            onTap: () {
              LiveSourcePage.open();
            },
          ),
        ],
      ],
    );
  }
}
