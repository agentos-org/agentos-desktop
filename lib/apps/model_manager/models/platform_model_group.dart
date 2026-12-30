import 'package:agentos_api/agentos_api.dart' show LlmModelBillingType;

import 'model_info.dart';

/// How a group of platform models is served.
enum PlatformModelGroupKind {
  /// Billed through a benefit card; [PlatformModelGroup.cardName] names the card, or is null when the server
  /// did not name it.
  benefitCard,

  /// Served by the free plan ([LlmModelBillingType.free]).
  free,

  /// Included in the paid subscription plan ([LlmModelBillingType.inPlan]).
  plan,

  /// Billed to the account balance by actual usage ([LlmModelBillingType.payAsYouGo]).
  payAsYouGo,

  /// Models without a (known) billing type, in a list where the other models do tell how they are billed.
  other,

  /// The server does not tell how the models are billed (open-source server).
  platform,
}

/// Platform models that are served the same way, shown as one collapsible group.
class PlatformModelGroup {
  final PlatformModelGroupKind kind;

  /// Stable key of the group; the collapse state and whole-group switch are located through it.
  final String key;

  /// Name of the benefit card of a [PlatformModelGroupKind.benefitCard] group, which identifies the card.
  /// Null for the other groups, and for the group of benefit card models the server gave no card name.
  final String? cardName;

  final List<ModelInfo> models;

  const PlatformModelGroup({
    required this.kind,
    required this.key,
    required this.models,
    this.cardName,
  });

  /// Name of the plan a [PlatformModelGroupKind.plan] group stands for, in the current language.
  ///
  /// The models of one user normally share one plan; when they do not, the distinct names are joined by " / " in
  /// the order of the models. Null for the other kinds of group, and when the server named no plan.
  String? get planName {
    if (kind != PlatformModelGroupKind.plan) return null;
    final names = <String>[];
    for (final model in models) {
      final name = model.localizedPlanName?.trim();
      if (name != null && name.isNotEmpty && !names.contains(name)) names.add(name);
    }
    return names.isEmpty ? null : names.join(' / ');
  }

  static const String freeKey = 'free';
  static const String planKey = 'plan';
  static const String payAsYouGoKey = 'pay-as-you-go';
  static const String otherKey = 'other';
  static const String platformKey = 'platform';

  /// Key of the group of benefit card models without a card name.
  static const String unresolvedBenefitCardKey = 'benefit-card';

  /// Key of the group of the benefit card with the given name.
  static String benefitCardKey(String cardName) => 'benefit-card:$cardName';
}

/// Groups the platform models by how they are served, using only the billing fields the server sent with
/// each model (`billingType`, `cardName`).
///
/// - Without any `billingType` in the list (the open-source server has no billing) a single generic group is
///   returned and the page stays flat.
/// - Otherwise the models are split by their `billingType` into the free, plan and pay-as-you-go groups, and
///   every benefit card model goes to the group of its `cardName`, which is the only identifier of a card. A
///   benefit card model without a card name goes to a group of its own. The models of unknown billing type
///   form the `other` group.
///
/// The groups come in the order free, plan, pay as you go, other, then the benefit cards (by name), then the
/// group of nameless ones. Models keep their order within a group, and a group with no model is left out.
List<PlatformModelGroup> groupPlatformModels(List<ModelInfo> models) {
  if (models.isEmpty) return const [];

  if (!models.any((m) => m.billingType != null)) {
    return [
      PlatformModelGroup(
        kind: PlatformModelGroupKind.platform,
        key: PlatformModelGroup.platformKey,
        models: List.unmodifiable(models),
      ),
    ];
  }

  final free = <ModelInfo>[];
  final plan = <ModelInfo>[];
  final payAsYouGo = <ModelInfo>[];
  final other = <ModelInfo>[];
  final unresolved = <ModelInfo>[];
  final byCard = <String, List<ModelInfo>>{};

  for (final model in models) {
    switch (model.billingType) {
      case LlmModelBillingType.free:
        free.add(model);
      case LlmModelBillingType.inPlan:
        plan.add(model);
      case LlmModelBillingType.payAsYouGo:
        payAsYouGo.add(model);
      case LlmModelBillingType.benefitCard:
        final cardName = model.cardName?.trim() ?? '';
        if (cardName.isEmpty) {
          unresolved.add(model);
        } else {
          byCard.putIfAbsent(cardName, () => []).add(model);
        }
      case null:
        other.add(model);
    }
  }

  final cardNames = byCard.keys.toList()
    ..sort((a, b) {
      final byName = a.toLowerCase().compareTo(b.toLowerCase());
      return byName != 0 ? byName : a.compareTo(b);
    });

  return [
    if (free.isNotEmpty)
      PlatformModelGroup(
        kind: PlatformModelGroupKind.free,
        key: PlatformModelGroup.freeKey,
        models: List.unmodifiable(free),
      ),
    if (plan.isNotEmpty)
      PlatformModelGroup(
        kind: PlatformModelGroupKind.plan,
        key: PlatformModelGroup.planKey,
        models: List.unmodifiable(plan),
      ),
    if (payAsYouGo.isNotEmpty)
      PlatformModelGroup(
        kind: PlatformModelGroupKind.payAsYouGo,
        key: PlatformModelGroup.payAsYouGoKey,
        models: List.unmodifiable(payAsYouGo),
      ),
    if (other.isNotEmpty)
      PlatformModelGroup(
        kind: PlatformModelGroupKind.other,
        key: PlatformModelGroup.otherKey,
        models: List.unmodifiable(other),
      ),
    for (final cardName in cardNames)
      PlatformModelGroup(
        kind: PlatformModelGroupKind.benefitCard,
        key: PlatformModelGroup.benefitCardKey(cardName),
        cardName: cardName,
        models: List.unmodifiable(byCard[cardName]!),
      ),
    if (unresolved.isNotEmpty)
      PlatformModelGroup(
        kind: PlatformModelGroupKind.benefitCard,
        key: PlatformModelGroup.unresolvedBenefitCardKey,
        models: List.unmodifiable(unresolved),
      ),
  ];
}
