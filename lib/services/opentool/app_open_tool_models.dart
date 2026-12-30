import 'package:agentos_api/agentos_api.dart' show AppOpenToolFunction;

class AppOpenToolRecord {
  const AppOpenToolRecord({
    required this.bundleId,
    required this.name,
    required this.version,
    required this.trusted,
    required this.enabledMethods,
    required this.functions,
  });

  final String bundleId;
  final String name;
  final String version;
  final bool trusted;
  final Set<String> enabledMethods;
  final List<AppOpenToolFunction> functions;

  AppOpenToolRecord copyWith({
    String? name,
    String? version,
    bool? trusted,
    Set<String>? enabledMethods,
    List<AppOpenToolFunction>? functions,
  }) => AppOpenToolRecord(
    bundleId: bundleId,
    name: name ?? this.name,
    version: version ?? this.version,
    trusted: trusted ?? this.trusted,
    enabledMethods: enabledMethods ?? this.enabledMethods,
    functions: functions ?? this.functions,
  );

  Map<String, Object?> toJson() => {
    'bundleId': bundleId,
    'name': name,
    'version': version,
    'trusted': trusted,
    'enabledMethods': enabledMethods.toList()..sort(),
    'functions': functions.map((function) => function.toJson()).toList(),
  };

  factory AppOpenToolRecord.fromJson(Map<dynamic, dynamic> json) =>
      AppOpenToolRecord(
        bundleId: json['bundleId'] as String,
        name: json['name'] as String,
        version: json['version'] as String,
        trusted: json['trusted'] == true,
        enabledMethods: ((json['enabledMethods'] as List?) ?? const [])
            .whereType<String>()
            .toSet(),
        functions: ((json['functions'] as List?) ?? const [])
            .whereType<Map>()
            .map(AppOpenToolFunction.fromJson)
            .toList(),
      );
}
