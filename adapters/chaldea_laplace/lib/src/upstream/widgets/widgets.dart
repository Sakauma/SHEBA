// SPDX-License-Identifier: AGPL-3.0-only
// Headless widget stubs replacing `widgets/widgets.dart`.
// ignore_for_file: type=lint

import 'package:material_ui/material_ui.dart';

export 'package:material_ui/material_ui.dart';

class ImageWithTextOption {
  const ImageWithTextOption({
    this.text,
    this.padding,
    this.fontSize,
    this.width,
    this.height,
    this.alignment,
    this.borderRadius,
    this.fit,
    this.placeholder,
    this.errorWidget,
  });

  final String? text;
  final EdgeInsets? padding;
  final double? fontSize;
  final double? width;
  final double? height;
  final AlignmentGeometry? alignment;
  final BorderRadius? borderRadius;
  final BoxFit? fit;
  final WidgetBuilder? placeholder;
  final Widget Function(BuildContext, String, Object)? errorWidget;

  ImageWithTextOption merge(ImageWithTextOption? other) => other ?? this;
}

class ImageWithText extends StatelessWidget {
  const ImageWithText({
    super.key,
    this.image,
    this.text,
    this.width,
    this.height,
    this.padding,
    this.option,
    this.onTap,
  });

  final Widget? image;
  final String? text;
  final double? width;
  final double? height;
  final EdgeInsetsGeometry? padding;
  final ImageWithTextOption? option;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class CachedImage extends StatelessWidget {
  const CachedImage({
    super.key,
    required this.imageUrl,
    this.width,
    this.height,
    this.aspectRatio,
    this.fit,
    this.placeholder,
    this.errorWidget,
  });

  final String imageUrl;
  final double? width;
  final double? height;
  final double? aspectRatio;
  final BoxFit? fit;
  final Object? placeholder;
  final Object? errorWidget;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class CenterWidgetSpan extends WidgetSpan {
  const CenterWidgetSpan({
    required super.child,
    super.alignment = PlaceholderAlignment.middle,
    super.baseline,
    super.style,
  });
}

Widget cardIconBuilder({
  BuildContext? context,
  String? icon,
  double? width,
  double? height,
  EdgeInsetsGeometry? padding,
  String? text,
  VoidCallback? onTap,
  bool? favorite,
  Object? badge,
  ImageWithTextOption? option,
}) =>
    const SizedBox.shrink();

class SimpleConfirmDialog extends StatelessWidget {
  const SimpleConfirmDialog({
    super.key,
    this.title,
    this.content,
    this.actions,
    this.scrollable = false,
    this.showOk = true,
    this.showCancel = true,
    this.contentPadding,
  });

  final Widget? title;
  final Widget? content;
  final List<Widget>? actions;
  final bool scrollable;
  final bool showOk;
  final bool showCancel;
  final EdgeInsetsGeometry? contentPadding;

  Future<T?> showDialog<T>(BuildContext? context) async => null;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

typedef SimpleCancelOkDialog = SimpleConfirmDialog;
