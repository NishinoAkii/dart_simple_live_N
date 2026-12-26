import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/constant.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/services/app_update/release_api.dart';
import 'package:simple_live_tv_app/services/app_update/release_models.dart';
import 'package:simple_live_tv_app/services/app_update/update_downloader.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_button.dart';
import 'package:simple_live_tv_app/widgets/remote_scroll_area.dart';

/// 更新对话框里选的：立即更新、稍后、跳过这个版本
enum UpdateChoice { update, later, skip }

/// 文件大小，如 38.2 MB
String formatFileSize(num bytes) {
  if (bytes >= 1024 * 1024 * 1024) {
    return "${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB";
  }
  if (bytes >= 1024 * 1024) {
    return "${(bytes / 1024 / 1024).toStringAsFixed(1)} MB";
  }
  if (bytes >= 1024) {
    return "${(bytes / 1024).toStringAsFixed(0)} KB";
  }
  return "${bytes.toInt()} B";
}

/// 更新内容的一行
class NoteLine {
  /// 0 正文，1 标题，2 列表项
  final int kind;

  /// 列表的缩进层级
  final int level;
  final String text;

  const NoteLine(this.kind, this.text, {this.level = 0});
}

/// Release 正文（CHANGELOG 的一节）：认标题、列表，链接和加粗只留文字（同手机版）
class UpdateNotes {
  UpdateNotes._();

  static final RegExp _link = RegExp(r"\[([^\]]*)\]\([^)]*\)");
  static final RegExp _emphasis = RegExp(r"\*\*|__|`");
  static final RegExp _bullet = RegExp(r"^(\s*)[-*+]\s+(.*)$");
  static final RegExp _heading = RegExp(r"^#{1,6}\s+(.*)$");

  static String _inline(String text) =>
      text.replaceAllMapped(_link, (m) => m[1]!).replaceAll(_emphasis, "");

  static List<NoteLine> parse(String body) {
    var lines = <NoteLine>[];
    for (var raw in body.replaceAll("\r\n", "\n").split("\n")) {
      if (raw.trim().isEmpty) {
        continue;
      }
      var heading = _heading.firstMatch(raw.trim());
      if (heading != null) {
        lines.add(NoteLine(1, _inline(heading[1]!)));
        continue;
      }
      var bullet = _bullet.firstMatch(raw);
      if (bullet != null) {
        lines.add(NoteLine(
          2,
          _inline(bullet[2]!),
          level: bullet[1]!.replaceAll("\t", "  ").length ~/ 2,
        ));
        continue;
      }
      lines.add(NoteLine(0, _inline(raw.trim())));
    }
    return lines;
  }
}

/// 对话框底部的一排按钮（遥控器左右切换）
Widget _actions(List<Widget> buttons) => Padding(
      padding: EdgeInsets.only(top: 32.w),
      child: Wrap(
        alignment: WrapAlignment.end,
        spacing: 24.w,
        runSpacing: 16.w,
        children: buttons,
      ),
    );

/// 电视上的对话框外框：深色卡片、大字
Widget _frame({
  required String title,
  required List<Widget> children,
  double? width,
}) {
  return Dialog(
    backgroundColor: Get.theme.cardColor,
    surfaceTintColor: Colors.transparent,
    shape: RoundedRectangleBorder(borderRadius: AppStyle.radius16),
    child: SizedBox(
      width: width ?? 1000.w,
      child: Padding(
        padding: EdgeInsets.fromLTRB(48.w, 40.w, 48.w, 40.w),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: AppStyle.titleStyleWhite),
            AppStyle.vGap24,
            ...children,
          ],
        ),
      ),
    ),
  );
}

TextStyle get _grey =>
    AppStyle.textStyleWhite.copyWith(color: Colors.white60, fontSize: 26.w);

/// 发现新版本：版本、日期、更新内容（焦点移上去后上下键滚动），
/// 立即更新（这台设备没有能装的包时是“前往下载”）、稍后、跳过这个版本
class UpdateDialog extends StatefulWidget {
  final AppRelease release;
  final LocalBuild local;

  /// 这台设备要下载的安装包；没有时为 null
  final ReleaseAsset? asset;

  /// 下载以后会怎样（安装方式给的一句话）
  final String installNote;

  const UpdateDialog({
    required this.release,
    required this.local,
    this.asset,
    this.installNote = "",
    super.key,
  });

  static Future<UpdateChoice?> show(UpdateDialog dialog) =>
      Get.dialog<UpdateChoice>(dialog, barrierDismissible: false);

  /// 安装包大小和下载以后会怎样，如“安装包 38.2 MB · 下载完成后打开系统安装界面”
  String get installLine {
    var asset = this.asset;
    if (asset == null) {
      return "";
    }
    return [
      if (asset.size > 0) "安装包 {size}".tf({"size": formatFileSize(asset.size)}),
      if (installNote.isNotEmpty) installNote,
    ].join(" · ");
  }

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  final notesNode = AppFocusNode();
  final updateNode = AppFocusNode();
  final laterNode = AppFocusNode();
  final skipNode = AppFocusNode();
  final scroll = ScrollController();

  @override
  void dispose() {
    for (var node in [notesNode, updateNode, laterNode, skipNode]) {
      node.dispose();
    }
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    var release = widget.release;
    var local = widget.local;
    var date = release.publishedAt;
    var info = [
      ReleaseParser.displayVersion(release),
      if (date != null) DateFormat("yyyy-MM-dd").format(date.toLocal()),
    ].join(" · ");
    var current =
        local.build > 0 ? "${local.version}（${local.build}）" : local.version;
    var line = widget.installLine;
    var notes = UpdateNotes.parse(release.body);
    return _frame(
      title: "发现新版本".t,
      children: [
        Text(info, style: AppStyle.textStyleWhite),
        AppStyle.vGap8,
        Text("当前版本 {version}".tf({"version": current}), style: _grey),
        if (line.isNotEmpty) ...[
          AppStyle.vGap8,
          Text(line, style: _grey),
        ],
        if (widget.asset == null) ...[
          AppStyle.vGap8,
          Text(
            "这个版本没有适合这台设备的电视安装包".t,
            style: _grey.copyWith(color: Colors.orangeAccent),
          ),
        ],
        AppStyle.vGap24,
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: 420.w),
          child: RemoteScrollArea(
            controller: scroll,
            focusNode: notesNode,
            child: SingleChildScrollView(
              controller: scroll,
              child: _NotesView(notes),
            ),
          ),
        ),
        _actions([
          HighlightButton(
            focusNode: skipNode,
            text: "跳过这个版本".t,
            onTap: () => Get.back(result: UpdateChoice.skip),
          ),
          HighlightButton(
            focusNode: laterNode,
            text: "稍后".t,
            onTap: () => Get.back(result: UpdateChoice.later),
          ),
          HighlightButton(
            focusNode: updateNode,
            autofocus: true,
            text: widget.asset != null ? "立即更新".t : "前往下载".t,
            onTap: () => Get.back(result: UpdateChoice.update),
          ),
        ]),
      ],
    );
  }
}

class _NotesView extends StatelessWidget {
  final List<NoteLine> lines;
  const _NotesView(this.lines);

  @override
  Widget build(BuildContext context) {
    var body = AppStyle.textStyleWhite.copyWith(fontSize: 26.w);
    if (lines.isEmpty) {
      return Text("这个版本没有写更新内容".t, style: body);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var line in lines)
          switch (line.kind) {
            1 => Padding(
                padding: EdgeInsets.only(top: 12.w, bottom: 6.w),
                child: Text(
                  line.text,
                  style: body.copyWith(fontWeight: FontWeight.bold),
                ),
              ),
            2 => Padding(
                padding: EdgeInsets.only(left: 24.w * line.level, bottom: 6.w),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text("• ", style: body),
                    Expanded(child: Text(line.text, style: body)),
                  ],
                ),
              ),
            _ => Padding(
                padding: EdgeInsets.only(bottom: 6.w),
                child: Text(line.text, style: body),
              ),
          },
      ],
    );
  }
}

/// 下载的过程：交给对话框一个下载函数，它带着进度回调和取消用的 token
typedef UpdateDownloadRun = Future<UpdateDownloadResult> Function(
  void Function(DownloadProgress progress) onProgress,
  CancelToken cancelToken,
);

/// 下载进度：百分比、大小、速度、取消（返回键也是取消）。下完（或出错、取消）自己关掉，
/// 返回 [UpdateDownloadResult]，或者出错时的异常（取消是 [DownloadCancelled]）
class UpdateDownloadDialog extends StatefulWidget {
  final UpdateDownloadRun run;
  const UpdateDownloadDialog(this.run, {super.key});

  static Future<Object?> show(UpdateDownloadRun run) =>
      Get.dialog<Object?>(UpdateDownloadDialog(run), barrierDismissible: false);

  @override
  State<UpdateDownloadDialog> createState() => _UpdateDownloadDialogState();
}

class _UpdateDownloadDialogState extends State<UpdateDownloadDialog> {
  final cancelToken = CancelToken();
  final cancelNode = AppFocusNode();
  DownloadProgress _progress = const DownloadProgress(DownloadStage.preparing);
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    Object? result;
    try {
      result = await widget.run((progress) {
        if (mounted) {
          setState(() => _progress = progress);
        }
      }, cancelToken);
    } catch (e) {
      result = e;
    }
    _done = true;
    if (mounted) {
      Get.back(result: result);
    }
  }

  void _cancel() {
    if (!cancelToken.isCancelled) {
      cancelToken.cancel();
    }
  }

  @override
  void dispose() {
    // 对话框被关掉（如返回键）时也停下
    if (!_done) {
      _cancel();
    }
    cancelNode.dispose();
    super.dispose();
  }

  String get _stageText {
    switch (_progress.stage) {
      case DownloadStage.preparing:
        return "正在准备…".t;
      case DownloadStage.probing:
        return "正在测试下载源的速度…".t;
      case DownloadStage.downloading:
        return "正在从 {source} 下载".tf({"source": _progress.source});
      case DownloadStage.verifying:
        return "正在校验文件…".t;
    }
  }

  @override
  Widget build(BuildContext context) {
    var p = _progress;
    var fraction = p.fraction;
    var detail = p.stage != DownloadStage.downloading
        ? ""
        : [
            if (p.total > 0)
              "${formatFileSize(p.received)} / ${formatFileSize(p.total)}"
            else
              formatFileSize(p.received),
            if (p.speed > 0) "${formatFileSize(p.speed)}/s",
          ].join(" · ");
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _cancel();
        }
      },
      child: _frame(
        title: "下载更新".t,
        width: 900.w,
        children: [
          Text(_stageText, style: AppStyle.textStyleWhite),
          AppStyle.vGap24,
          ClipRRect(
            borderRadius: AppStyle.radius8,
            child: LinearProgressIndicator(
              value: p.stage == DownloadStage.downloading ? fraction : null,
              minHeight: 16.w,
              backgroundColor: Colors.white12,
              color: Colors.pinkAccent,
            ),
          ),
          AppStyle.vGap16,
          Row(
            children: [
              Expanded(child: Text(detail, style: _grey)),
              if (fraction != null && p.stage == DownloadStage.downloading)
                Text("${(fraction * 100).toStringAsFixed(0)}%", style: _grey),
            ],
          ),
          _actions([
            HighlightButton(
              focusNode: cancelNode,
              autofocus: true,
              text: "取消".t,
              onTap: _cancel,
            ),
          ]),
        ],
      ),
    );
  }
}

/// 还没允许“安装未知应用”：说明一下，可以打开系统设置，允许以后继续安装。
/// 返回 true 表示继续安装
class InstallPermissionDialog extends StatefulWidget {
  /// 打开系统的“安装未知应用”设置；系统没有这个页面时返回 false
  final Future<bool> Function() openSettings;

  /// 现在允许了没有
  final Future<bool> Function() canInstall;

  const InstallPermissionDialog({
    required this.openSettings,
    required this.canInstall,
    super.key,
  });

  static Future<bool> show(InstallPermissionDialog dialog) async =>
      await Get.dialog<bool>(dialog, barrierDismissible: false) ?? false;

  @override
  State<InstallPermissionDialog> createState() =>
      _InstallPermissionDialogState();
}

class _InstallPermissionDialogState extends State<InstallPermissionDialog> {
  final settingsNode = AppFocusNode();
  final continueNode = AppFocusNode();
  final cancelNode = AppFocusNode();

  /// 系统设置打不开：只能照着说明自己去找
  bool _noSettings = false;
  bool _stillDenied = false;

  @override
  void dispose() {
    settingsNode.dispose();
    continueNode.dispose();
    cancelNode.dispose();
    super.dispose();
  }

  Future<void> _openSettings() async {
    var opened = await widget.openSettings();
    if (!mounted) {
      return;
    }
    setState(() {
      _noSettings = !opened;
      _stillDenied = false;
    });
    if (opened) {
      continueNode.requestFocus();
    }
  }

  Future<void> _continue() async {
    if (await widget.canInstall()) {
      Get.back(result: true);
      return;
    }
    if (mounted) {
      setState(() => _stillDenied = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _frame(
      title: "需要允许安装应用".t,
      width: 1000.w,
      children: [
        Text(
          "安装包已下载并校验。系统要求先允许本应用“安装未知应用”，允许后回到这里继续安装".t,
          style: AppStyle.textStyleWhite.copyWith(fontSize: 28.w),
        ),
        if (_noSettings) ...[
          AppStyle.vGap16,
          Text(
            "这台设备打不开对应的设置页。请在系统设置中找到“应用”›“特殊应用权限”›“安装未知应用”（不同设备名称略有不同），允许 {name}"
                .tf({"name": Constant.kAppName}),
            style: _grey.copyWith(color: Colors.orangeAccent),
          ),
        ],
        if (_stillDenied) ...[
          AppStyle.vGap16,
          Text(
            "还没有允许，请先在系统设置里打开".t,
            style: _grey.copyWith(color: Colors.orangeAccent),
          ),
        ],
        _actions([
          HighlightButton(
            focusNode: cancelNode,
            text: "取消".t,
            onTap: () => Get.back(result: false),
          ),
          HighlightButton(
            focusNode: continueNode,
            text: "已允许，继续安装".t,
            onTap: _continue,
          ),
          HighlightButton(
            focusNode: settingsNode,
            autofocus: true,
            text: "打开系统设置".t,
            onTap: _openSettings,
          ),
        ]),
      ],
    );
  }
}

/// 一段说明加上网页的二维码（电视上不方便开网页，用手机扫码查看）：
/// 更新失败、没有适合的安装包时用
class QrInfoDialog extends StatefulWidget {
  final String title;
  final String message;
  final String url;

  const QrInfoDialog({
    required this.title,
    required this.message,
    required this.url,
    super.key,
  });

  static Future<void> show(QrInfoDialog dialog) => Get.dialog<void>(dialog);

  @override
  State<QrInfoDialog> createState() => _QrInfoDialogState();
}

class _QrInfoDialogState extends State<QrInfoDialog> {
  final closeNode = AppFocusNode();

  @override
  void dispose() {
    closeNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _frame(
      title: widget.title,
      width: 1100.w,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.message,
                    style: AppStyle.textStyleWhite.copyWith(fontSize: 28.w),
                  ),
                  if (widget.url.isNotEmpty) ...[
                    AppStyle.vGap24,
                    Text("用手机扫码打开：".t, style: _grey),
                    AppStyle.vGap8,
                    Text(widget.url, style: _grey),
                  ],
                ],
              ),
            ),
            if (widget.url.isNotEmpty) ...[
              AppStyle.hGap32,
              QrImageView(
                data: widget.url,
                version: QrVersions.auto,
                backgroundColor: Colors.white,
                padding: AppStyle.edgeInsetsA12,
                size: 300.w,
              ),
            ],
          ],
        ),
        _actions([
          HighlightButton(
            focusNode: closeNode,
            autofocus: true,
            text: "关闭".t,
            onTap: () => Get.back(),
          ),
        ]),
      ],
    );
  }
}
