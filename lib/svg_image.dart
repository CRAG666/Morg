import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:jovial_svg/jovial_svg.dart';

const _svgBounds = BoxConstraints(maxHeight: 300);

final _parsed = Expando<Object>();

Widget svgFromBytes(Uint8List bytes, {required TextStyle errorStyle}) =>
    switch (_parsed[bytes] ??= _parse(bytes)) {
      final ScalableImage image => ConstrainedBox(
        constraints: _svgBounds,
        child: ScalableImageWidget(si: image),
      ),
      final error => Text('$error', style: errorStyle),
    };

Object _parse(Uint8List bytes) {
  try {
    return ScalableImage.fromSvgString(utf8.decode(bytes));
  } catch (error) {
    // Malformed SVG is reported with jovial_svg's ParseError, which it does not export.
    return error;
  }
}

Widget svgFromUrl(String url) => ConstrainedBox(
  constraints: _svgBounds,
  child: ScalableImageWidget.fromSISource(
    si: ScalableImageSource.fromSvgHttpUrl(Uri.parse(url)),
  ),
);
