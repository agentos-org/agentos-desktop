import 'package:agentos_api/agentos_api.dart' show CustomModelEndpoint;
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../models/model_info.dart';

/// Spacing between two spec items (and between the alias and the first item) of a model line.
const double kModelSpecSpacing = 16;

/// A token count in the short form a provider quotes it in: `262144` -> `256K`, `128000` -> `128K`,
/// `1048576` -> `1M`, `1500000` -> `1.5M`, `4096` -> `4K`, `800` -> `800`.
///
/// Whole multiples win, in decimal first (`128000` -> `128K`) and then in binary (`131072` -> `128K`), so the usual
/// context sizes read exactly as they are advertised. Any other count is rounded to one decimal, without a trailing
/// `.0` (`6500` -> `6.5K`, `1024000` -> `1M`).
String formatCompactTokens(int value) {
  if (value < 1000) return '$value';

  if (value >= 1000000) {
    for (final unit in const [1000000, 1 << 20]) {
      if (value % unit == 0) return '${value ~/ unit}M';
    }
    return '${_oneDecimal(value / 1000000)}M';
  }

  for (final unit in const [1000, 1 << 10]) {
    if (value % unit == 0) return '${value ~/ unit}K';
  }
  // Just below a million would round to "1000K": that is a million.
  return value >= 999950 ? '1M' : '${_oneDecimal(value / 1000)}K';
}

/// [value] with one decimal, without a trailing `.0`.
String _oneDecimal(double value) {
  final text = value.toStringAsFixed(1);
  return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
}

/// The API protocols a model declares, as readable labels (such as `OpenAI Chat Completions`).
///
/// A path this version does not know is kept as it is, so nothing a model declares is ever hidden.
/// Empty when the model declares no protocol.
List<String> modelProtocolLabels(ModelInfo model) => [
  for (final path in model.modelEndpoints)
    CustomModelEndpoint.parse(path)?.label ?? path,
];

/// The spec items of a remote model, each a muted label followed by its value: `Context 256K`, `Max output 64K`
/// and `API protocol OpenAI Chat Completions`.
///
/// They are meant to share one line (a [Wrap] with [kModelSpecSpacing]) with the alias of the model, on the platform
/// rows and the custom model cards alike, so both tabs of the remote models page read the same. An item is only
/// there when its value is known:
/// - the context length when [ModelInfo.contextSize] is set;
/// - the maximum output length for chat models ([ModelInfo.displayMaxOutputTokens]);
/// - the protocol always, as "not declared" when the model declares none.
List<Widget> modelSpecItems(BuildContext context, ModelInfo model) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final labelStyle = TextStyle(
    fontSize: 12,
    color: isDark ? const Color(0xFF98989D) : const Color(0xFF86868B),
  );
  final valueStyle = TextStyle(
    fontSize: 12,
    color: isDark ? const Color(0xFFE5E5EA) : const Color(0xFF3A3A3C),
  );

  Widget item(Key key, String label, String value) => Text.rich(
    TextSpan(
      children: [
        TextSpan(text: label, style: labelStyle),
        const TextSpan(text: ' '),
        TextSpan(text: value, style: valueStyle),
      ],
    ),
    key: key,
  );

  final contextSize = model.contextSize;
  final maxOutput = model.displayMaxOutputTokens;
  final protocols = modelProtocolLabels(model);

  return [
    if (contextSize != null && contextSize > 0)
      item(
        const ValueKey('model-spec-context'),
        'modelContextLength'.tr,
        formatCompactTokens(contextSize),
      ),
    if (maxOutput != null && maxOutput > 0)
      item(
        const ValueKey('model-spec-max-output'),
        'modelMaxOutputLength'.tr,
        formatCompactTokens(maxOutput),
      ),
    item(
      const ValueKey('model-spec-protocol'),
      'modelEndpointProtocol'.tr,
      protocols.isEmpty ? 'modelEndpointUndeclared'.tr : protocols.join(', '),
    ),
  ];
}
