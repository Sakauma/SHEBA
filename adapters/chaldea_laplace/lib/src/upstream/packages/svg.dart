// SPDX-License-Identifier: AGPL-3.0-only
// Headless SVG widget/string stub for unused gamedata icon builders.
// ignore_for_file: type=lint

import 'package:material_ui/material_ui.dart';

class SvgStrings {
  SvgStrings._();
  static const String jpFlag = '';
  static const String cnFlag = '';
  static const String twFlag = '';
  static const String usFlag = '';
  static const String krFlag = '';
}

class SvgAsset extends StatelessWidget {
  final String assetName;
  final double? width;
  final double? height;
  final Color? color;

  const SvgAsset(this.assetName, {super.key, this.width, this.height, this.color});

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
