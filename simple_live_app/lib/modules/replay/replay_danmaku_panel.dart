import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/modules/live_room/danmaku_export_dialog.dart';
import 'package:simple_live_app/modules/replay/replay_controller.dart';
import 'package:simple_live_app/modules/replay/replay_format.dart';
import 'package:simple_live_app/modules/replay/replay_user_card.dart';
import 'package:simple_live_app/widgets/compact_buttons.dart';
import 'package:simple_live_app/widgets/glass_surface.dart';
import 'package:simple_live_app/widgets/emote_text.dart';
import 'package:simple_live_app/widgets/keep_typing.dart';
import 'package:simple_live_core/simple_live_core.dart';

/// 回放页侧栏的“弹幕”页：和直播间聊天一样的样式（字号、间距、气泡按聊天设置），
/// 弹幕后面标出时间点；右上角按钮展开搜索（按内容或发送者）。
class ReplayDanmakuPanel extends StatefulWidget {
  final ReplayController controller;
  const ReplayDanmakuPanel({required this.controller, super.key});

  @override
  State<ReplayDanmakuPanel> createState() => _ReplayDanmakuPanelState();
}

class _ReplayDanmakuPanelState extends State<ReplayDanmakuPanel> {
  final TextEditingController _text = TextEditingController();

  final FocusNode _focus = FocusNode();
  final ScrollController _scroll = ScrollController();
  bool _searchOpen = false;
  bool _bySender = false;

  /// 往上翻看时冻结列表（新弹幕不再把内容顶走），回到底部或点“最新”恢复
  List<LiveReplayDanmaku>? _frozen;

  ReplayController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onScroll() {
    // 列表是倒序的，offset 为 0 即最新弹幕所在的底部
    var away = _scroll.hasClients && _scroll.offset > 40;
    if (away && _frozen == null) {
      setState(() => _frozen = List.of(controller.recentDanmaku));
    } else if (!away && _frozen != null) {
      setState(() => _frozen = null);
    }
  }

  void _toLatest() {
    setState(() => _frozen = null);
    if (_scroll.hasClients) {
      _scroll.jumpTo(0);
    }
  }

  void _openSearch(bool portrait) {
    if (portrait) {
      _showSearchSheet();
      return;
    }
    setState(() => _searchOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  /// 把弹幕内容放进搜索框（按内容搜），不马上搜，等用户自己点搜索
  void _prefillSearch(String text) {
    var portrait = MediaQuery.orientationOf(context) == Orientation.portrait;
    setState(() => _bySender = false);
    _text.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _openSearch(portrait);
  }

  void _closeSearch() {
    _text.clear();
    controller.clearDanmakuSearch();
    setState(() => _searchOpen = false);
  }

  void _search() {
    if (_bySender) {
      controller.searchDanmakuSender(_text.text);
    } else {
      controller.searchDanmakuContent(_text.text);
    }
  }

  @override
  Widget build(BuildContext context) {
    // 竖屏时键盘会把侧栏挤得很小，改在底部弹窗里输入
    var portrait = MediaQuery.orientationOf(context) == Orientation.portrait;
    return Obx(() {
      var searching = controller.danmakuResultTitle.value.isNotEmpty;
      var showBar = _searchOpen && !portrait;
      // 最新的在下面（默认）或上面，和直播间聊天同一个设置
      var atBottom = AppSettingsController.instance.chatNewestAtBottom.value;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showBar)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 4, 2),
              child: _buildSearchField(inSheet: false),
            ),
          if (controller.danmakuLoading.value) _buildProgress(),
          if (searching) _buildResultHeader(),
          if (showBar || searching) const Divider(height: 1),
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                searching ? _buildResults() : _buildLiveList(atBottom),
                if (!showBar)
                  Positioned(
                    top: 4,
                    right: 4,
                    child: GlassGroup(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FloatingRoundButton(
                            tooltip: "导出弹幕（ASS）".t,
                            icon: Icons.file_download_outlined,
                            onPressed: () => showReplayExportDialog(controller),
                          ),
                          FloatingRoundButton(
                            tooltip:
                                atBottom ? "最新在下，点击切换为最新在上".t : "最新在上，点击切换为最新在下".t,
                            icon: atBottom
                                ? Icons.arrow_downward
                                : Icons.arrow_upward,
                            onPressed: () {
                              AppSettingsController.instance
                                  .setChatNewestAtBottom(!atBottom);
                              _toLatest();
                            },
                          ),
                          FloatingRoundButton(
                            tooltip: "搜索弹幕".t,
                            icon: Icons.search,
                            onPressed: () => _openSearch(portrait),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (_frozen != null && !searching)
                  Positioned(
                    right: 12,
                    top: atBottom ? null : 52,
                    bottom: atBottom ? 12 : null,
                    child: ElevatedButton.icon(
                      onPressed: _toLatest,
                      icon: Icon(
                        atBottom ? Icons.expand_more : Icons.expand_less,
                      ),
                      label: Text("最新".t),
                    ),
                  ),
              ],
            ),
          ),
        ],
      );
    });
  }


  Widget _gap() {
    return Obx(
      () => SizedBox(
        height: AppSettingsController.instance.chatTextGap.value * 2,
      ),
    );
  }

  Widget _buildLiveList(bool atBottom) {
    var list = _frozen ?? controller.recentDanmaku;
    if (list.isEmpty) {
      return Center(
        child: Text(
          "开始播放后显示当前进度的弹幕".t,
          style: const TextStyle(color: Colors.grey),
        ),
      );
    }
    // 最新的在最下面（或最上面），和直播间聊天一样
    return ListView.separated(
      controller: _scroll,
      reverse: atBottom,
      padding: AppStyle.edgeInsetsA12,
      itemCount: list.length,
      separatorBuilder: (_, __) => _gap(),
      itemBuilder: (_, i) => ReplayDanmakuItem(
        item: list[i],
        onTap: () => _showActions(list[i]),
      ),
    );
  }

  Widget _buildResults() {
    var results = controller.danmakuResults;
    if (results.isEmpty) {
      if (controller.danmakuLoading.value) {
        return const SizedBox.shrink();
      }
      return Center(
        child: Text("没有找到弹幕".t, style: const TextStyle(color: Colors.grey)),
      );
    }
    return ListView.separated(
      padding: AppStyle.edgeInsetsA12,
      itemCount: results.length,
      separatorBuilder: (_, __) => _gap(),
      itemBuilder: (_, i) => ReplayDanmakuItem(
        item: results[i],
        onTap: () => _showActions(results[i]),
      ),
    );
  }

  Widget _buildProgress() {
    var total = controller.danmakuTotal.value;
    var loaded = controller.danmakuLoaded.value;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LinearProgressIndicator(value: total == 0 ? null : loaded / total),
          AppStyle.vGap4,
          Text(
            "正在读取整场弹幕 {loaded}/{total} 段".tf({"loaded": loaded, "total": total}),
            style: const TextStyle(fontSize: 12, color: Colors.grey),
          ),
        ],
      ),
    );
  }

  Widget _buildResultHeader() {
    var title = controller.danmakuResultTitle.value;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 4, 0),
      child: Row(
        children: [
          Expanded(
            child: Text(
              controller.danmakuLoading.value
                  ? title
                  : "{title} · {danmakuResultsCount} 条".tf({"title": title, "danmakuResultsCount": controller.danmakuResults.length}),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
            ),
          ),
          TextButton(
            onPressed: () {
              controller.clearDanmakuSearch();
              if (!_searchOpen) {
                _text.clear();
              }
            },
            child: Text("返回实时弹幕".t),
          ),
        ],
      ),
    );
  }

  /// 搜索输入框和“内容/发送者”切换
  Widget _buildSearchField({required bool inSheet}) {
    return StatefulBuilder(
      builder: (context, setLocal) {
        void submit() {
          if (inSheet && (ModalRoute.of(context)?.isCurrent ?? false)) {
            Navigator.of(context).pop();
          }
          _search();
        }

        void choose(bool bySender) {
          setLocal(() {});
          setState(() => _bySender = bySender);
        }

        // 一行：输入框、内容/发送者、搜索（按钮看起来小，点击范围 40 像素）。
        // 两个按钮算在输入框的点击范围里，电脑上点它们光标不离开输入框
        return TextFieldTapRegion(
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _text,
                  focusNode: inSheet ? null : _focus,
                  autofocus: inSheet,
                  textInputAction: TextInputAction.search,
                  // 搜完光标留在输入框里；手机上点别处收起键盘
                  onEditingComplete: keepTyping(_text),
                  onTapOutside: (_) =>
                      FocusManager.instance.primaryFocus?.unfocus(),
                  style: const TextStyle(fontSize: 14),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: _bySender ? "输入 UID 或用户名".t : "搜索弹幕内容".t,
                    border: const OutlineInputBorder(),
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                    suffixIconConstraints:
                        const BoxConstraints.tightFor(width: 36, height: 36),
                    suffixIcon: inSheet
                        ? IconButton(
                            tooltip: "清空".t,
                            padding: EdgeInsets.zero,
                            icon: const Icon(Icons.clear, size: 16),
                            onPressed: _text.clear,
                          )
                        : IconButton(
                            tooltip: "关闭搜索".t,
                            padding: EdgeInsets.zero,
                            icon: const Icon(Icons.close, size: 16),
                            onPressed: _closeSearch,
                          ),
                  ),
                  onSubmitted: (_) => submit(),
                ),
              ),
              const SizedBox(width: 6),
              SmallToggle(
                label: _bySender ? "发送者".t : "内容".t,
                selected: true,
                onTap: () => choose(!_bySender),
              ),
              IconButton(
                constraints: const BoxConstraints.tightFor(width: 40, height: 40),
                padding: EdgeInsets.zero,
                iconSize: 20,
                tooltip: "搜索".t,
                icon: const Icon(Icons.search),
                onPressed: submit,
              ),
            ],
          ),
        );
      },
    );
  }

  void _showSearchSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 600),
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
        ),
        child: SafeArea(
          child: Padding(
            padding: AppStyle.edgeInsetsA12,
            child: _buildSearchField(inSheet: true),
          ),
        ),
      ),
    );
  }

  /// 点一条弹幕弹出的卡片（屏蔽、备注在 replay_user_card.dart）
  void _showActions(LiveReplayDanmaku item) {
    showReplayDanmakuCard(
      controller: controller,
      item: item,
      onSearch: () => _prefillSearch(item.content),
    );
  }
}

/// 一条回放弹幕：样式与直播间聊天消息相同，弹幕后面是时间点。
/// 聊天回放有发送者名字时显示在前面。
class ReplayDanmakuItem extends StatelessWidget {
  final LiveReplayDanmaku item;
  final VoidCallback onTap;
  const ReplayDanmakuItem({
    required this.item,
    required this.onTap,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      onLongPress: onTap,
      borderRadius: AppStyle.radius4,
      child: Obx(() {
        var settings = AppSettingsController.instance;
        var size = settings.chatTextSize.value;
        var text = Text.rich(
          TextSpan(
            children: [
              if (item.senderName.isNotEmpty)
                TextSpan(
                  text: "${item.senderName}：",
                  style: const TextStyle(color: Colors.grey),
                ),
              emoteTextSpan(
                item.content,
                item.emotes,
                fontSize: size,
                style: TextStyle(
                  color: Get.isDarkMode ? Colors.white : AppColors.black333,
                ),
              ),
              TextSpan(
                text: "  ${ReplayFormat.duration(item.progress ~/ 1000)}",
                style: TextStyle(
                  color: Colors.grey,
                  fontSize: size * 0.8,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          style: TextStyle(fontSize: size),
        );
        if (!settings.chatBubbleStyle.value) {
          return text;
        }
        return Row(
          mainAxisAlignment: MainAxisAlignment.start,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Flexible(
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.blueGrey.withAlpha(25),
                  borderRadius: const BorderRadius.only(
                    topRight: Radius.circular(12),
                    bottomLeft: Radius.circular(12),
                    bottomRight: Radius.circular(12),
                  ),
                ),
                padding: AppStyle.edgeInsetsA4.copyWith(left: 12, right: 12),
                child: text,
              ),
            ),
          ],
        );
      }),
    );
  }
}
