import 'dart:math' as math;
import 'package:flutter/material.dart';

/// 移动端横屏布局的尺寸计算
///
/// 统一计算抽屉与弹窗在移动端横屏下的尺寸，竖屏保持原有尺寸
class MobileLayout {
  MobileLayout._();

  /// 当前是否为横屏
  static bool isLandscape(BuildContext context) =>
      MediaQuery.orientationOf(context) == Orientation.landscape;

  // ================= 工作台抽屉 =================

  /// 竖屏抽屉占屏幕宽度的比例
  static const double _portraitDrawerWidthFactor = 0.75;

  /// 横屏抽屉内容的宽度范围
  static const double _landscapeDrawerMinWidth = 300;
  static const double _landscapeDrawerMaxWidth = 360;

  /// 横屏抽屉内容占屏幕宽度的比例
  static const double _landscapeDrawerWidthFactor = 0.42;

  /// 计算移动端左右抽屉的总宽度
  ///
  /// 竖屏维持屏宽的 75%；横屏按比例取值并限制在舒适范围内，
  /// 再补上抽屉所在侧的刘海安全区，保证抽屉内容宽度一致
  static double drawerWidth(BuildContext context, {bool fromRight = false}) {
    final Size screen = MediaQuery.sizeOf(context);
    if (!isLandscape(context)) {
      return screen.width * _portraitDrawerWidthFactor;
    }
    final double contentWidth = (screen.width * _landscapeDrawerWidthFactor)
        .clamp(_landscapeDrawerMinWidth, _landscapeDrawerMaxWidth)
        .toDouble();
    final EdgeInsets padding = MediaQuery.paddingOf(context);
    return contentWidth + (fromRight ? padding.right : padding.left);
  }

  // ================= 弹窗尺寸 =================

  /// 竖屏弹窗距屏幕左右两侧的最小间距
  static const double _portraitDialogHorizontalMargin = 20;

  /// 横屏弹窗距屏幕左右两侧的最小间距
  static const double _landscapeDialogHorizontalMargin = 24;

  /// 竖屏弹窗距安全区上下边缘的最小留白
  static const double _portraitDialogVerticalMargin = 24;

  /// 横屏弹窗距安全区上下边缘的最小留白
  static const double _landscapeDialogVerticalMargin = 12;

  /// 横屏弹窗宽度占屏幕宽度的上限比例
  static const double _landscapeDialogMaxWidthFactor = 0.78;

  /// 弹窗距安全区上下边缘的最小留白
  static double dialogVerticalMargin(BuildContext context) => isLandscape(context)
      ? _landscapeDialogVerticalMargin
      : _portraitDialogVerticalMargin;

  /// 计算移动端弹窗的实际宽度
  ///
  /// 竖屏仅收窄超出屏宽的声明宽度；横屏可通过 [landscapeWidth] 放宽，
  /// 同时受屏宽上限约束
  static double dialogWidth(
    BuildContext context, {
    required double width,
    double? landscapeWidth,
  }) {
    final double screenWidth = MediaQuery.sizeOf(context).width;
    final bool landscape = isLandscape(context);
    final double declaredWidth = landscape ? (landscapeWidth ?? width) : width;
    final double horizontalMargin = landscape
        ? _landscapeDialogHorizontalMargin
        : _portraitDialogHorizontalMargin;
    final double maxWidth = landscape
        ? math.min(
            screenWidth - horizontalMargin * 2,
            screenWidth * _landscapeDialogMaxWidthFactor,
          )
        : screenWidth - horizontalMargin * 2;
    return math.min(declaredWidth, maxWidth);
  }
}
