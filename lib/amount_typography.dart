import 'package:flutter/material.dart';

const _figures = [FontFeature.tabularFigures(), FontFeature.liningFigures()];
final _inlineAmount =
    RegExp(r'[-+]?(?:¥[0-9,]+(?:\.[0-9]{2})?|[0-9][0-9,]*\.[0-9]{2})');

TextStyle amountStyle(TextStyle base, {bool core = false}) => base.copyWith(
      fontFamily: 'Manrope',
      fontFeatures: _figures,
      fontWeight: core ? FontWeight.w500 : FontWeight.w400,
      letterSpacing: core ? -(base.fontSize ?? 16) * .015 : 0,
    );

String displayAmount(String value, {bool groupWrap = false}) {
  final amount = value.startsWith('-') ? '−${value.substring(1)}' : value;
  // Keep the decimal point and cents attached to the last integer group.
  return groupWrap ? amount.replaceAll(',', ',\u200b') : amount;
}

TextSpan inlineAmounts(String value, TextStyle style, {TextStyle? numbers}) {
  final spans = <TextSpan>[];
  final numericStyle = amountStyle(numbers ?? style);
  var position = 0;
  for (final match in _inlineAmount.allMatches(value)) {
    if (position < match.start) {
      spans.add(TextSpan(text: value.substring(position, match.start)));
    }
    spans.add(TextSpan(text: displayAmount(match[0]!), style: numericStyle));
    position = match.end;
  }
  if (position < value.length) {
    spans.add(TextSpan(text: value.substring(position)));
  }
  return TextSpan(style: style, children: spans);
}
