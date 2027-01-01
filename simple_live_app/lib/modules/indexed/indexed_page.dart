import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/widgets/glass_surface.dart';

import 'indexed_controller.dart';
import 'package:simple_live_app/i18n/i18n.dart';

class IndexedPage extends GetView<IndexedController> {
  const IndexedPage({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    // 在外观设置里切换后会重建整个界面，这里不用监听
    var glass = GlassStyle.enabled;
    return OrientationBuilder(
      builder: (context, orientation) {
        return Scaffold(
          extendBody: glass,
          body: Row(
            children: [
              Visibility(
                visible: orientation == Orientation.landscape,
                child: Obx(
                  () => glass
                      ? SafeArea(
                          right: false,
                          // Scaffold 有底栏时把下面的安全区去掉了，从外面取
                          minimum: EdgeInsets.fromLTRB(
                            8,
                            8,
                            8,
                            math.max(8, MediaQuery.paddingOf(context).bottom),
                          ),
                          child: GlassSurface(
                            radius: 24,
                            child: _buildRail(glass: true),
                          ),
                        )
                      : _buildRail(),
                ),
              ),
              Expanded(
                child: Obx(
                  () => Container(
                    decoration: BoxDecoration(
                      border: Border(
                        left: orientation == Orientation.landscape && !glass
                            ? BorderSide(
                                color: Colors.grey.withAlpha(50),
                                width: 1,
                              )
                            : BorderSide.none,
                      ),
                    ),
                    child: glass
                        ? GlassBarInset(child: _buildPages())
                        : _buildPages(),
                  ),
                ),
              ),
            ],
          ),
          bottomNavigationBar: Visibility(
            visible: orientation == Orientation.portrait,
            child: Obx(
              () => glass
                  ? GlassBottomBar(height: 56, child: _buildBar(glass: true))
                  : _buildBar(),
            ),
          ),
        );
      },
    );
  }

  // 下面三个在 Obx 里调用

  Widget _buildPages() {
    return IndexedStack(
      index: controller.index.value,
      children: controller.pages,
    );
  }

  /// 横屏时左边的导航，[glass] 为 true 时放在玻璃上，自己不画底色
  Widget _buildRail({bool glass = false}) {
    return NavigationRail(
      selectedIndex: controller.index.value,
      onDestinationSelected: controller.setIndex,
      backgroundColor: glass ? Colors.transparent : null,
      labelType: NavigationRailLabelType.none,
      destinations: controller.items
          .map(
            (item) => NavigationRailDestination(
              icon: Icon(item.iconData),
              label: Text("${item.title}##tab".t),
              padding: AppStyle.edgeInsetsV8,
            ),
          )
          .toList(),
    );
  }

  /// [glass] 为 true 时放在玻璃上：自己不画底色，点选、提示、读屏都和原来一样
  Widget _buildBar({bool glass = false}) {
    return NavigationBar(
      selectedIndex: controller.index.value,
      onDestinationSelected: controller.setIndex,
      height: 56,
      backgroundColor: glass ? Colors.transparent : null,
      elevation: glass ? 0 : null,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
      destinations: controller.items
          .map(
            (item) => NavigationDestination(
              icon: Icon(item.iconData),
              label: "${item.title}##tab".t,
            ),
          )
          .toList(),
    );
  }
}
