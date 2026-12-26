import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Linux：系统里没有 libmpv（播放用的库，没有打包进程序）时启动显示这一页，说明怎么装。
/// 这时设置、翻译都还没读，中英文一起写
class MissingLibmpvApp extends StatelessWidget {
  const MissingLibmpvApp({super.key});

  static const commands = [
    ("Debian / Ubuntu", "sudo apt install libmpv2"),
    ("Fedora", "sudo dnf install mpv-libs"),
    ("Arch", "sudo pacman -S mpv"),
  ];

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: "Simple Live N",
      debugShowCheckedModeBanner: false,
      theme: ThemeData(useMaterial3: true),
      darkTheme: ThemeData.dark(useMaterial3: true),
      home: Scaffold(
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Builder(builder: (context) {
                var theme = Theme.of(context);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text("缺少 libmpv", style: theme.textTheme.headlineSmall),
                    Text("libmpv is missing", style: theme.textTheme.titleMedium),
                    const SizedBox(height: 16),
                    const Text("Simple Live N 用系统里的 libmpv 播放视频，安装后重新打开程序。"),
                    const Text(
                        "Simple Live N plays video with the system libmpv. Install it, then open the app again."),
                    const SizedBox(height: 16),
                    for (var (name, command) in commands)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(name),
                        subtitle: SelectableText(
                          command,
                          style: const TextStyle(fontFamily: "monospace"),
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.copy),
                          onPressed: () =>
                              Clipboard.setData(ClipboardData(text: command)),
                        ),
                      ),
                    const SizedBox(height: 16),
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton(
                        onPressed: () => exit(0),
                        child: const Text("退出 / Quit"),
                      ),
                    ),
                  ],
                );
              }),
            ),
          ),
        ),
      ),
    );
  }
}
