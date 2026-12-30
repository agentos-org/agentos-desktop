import 'package:agentos_api/agentos_api.dart' show LlmModelBillingType;

/// ModelKit model capabilities (GET /modelkit/system/models -> capabilities)
class RemoteModelCapabilitiesDto {
  final bool toolCall;
  final bool vision;
  final bool stream;
  final bool reasoning;

  const RemoteModelCapabilitiesDto({
    this.toolCall = false,
    this.vision = false,
    this.stream = true,
    this.reasoning = true,
  });

  factory RemoteModelCapabilitiesDto.fromJson(dynamic json) {
    if (json is! Map<String, dynamic>) {
      return const RemoteModelCapabilitiesDto();
    }
    return RemoteModelCapabilitiesDto(
      toolCall: json['tool_call'] as bool? ?? false,
      vision: json['vision'] as bool? ?? false,
      stream: json['stream'] as bool? ?? true,
      reasoning: json['reasoning'] as bool? ?? true,
    );
  }
}

/// Remote model DTO, corresponding to a single record of GET /modelkit/system/models (ModelKit wire schema)
///
/// The `description` the server sends is deliberately not read: a system model never carries a description,
/// whatever the server returns, so the DTO has no such field.
class RemoteModelDto {
  final String id;
  final String name;
  final String alias;
  final String task;
  final List<String> modelEndpoints;
  final List<String> input;
  final List<String> output;
  final RemoteModelCapabilitiesDto capabilities;
  final int? contextWindowSize;

  /// Maximum output tokens per request (the platform's maxTokens, external field name maxOutputTokens);
  /// null when missing or non-positive.
  final int? maxOutputTokens;
  final bool isRemote;
  final bool isCustom;
  final String? apiKey;

  /// How the model is billed (`billingType` of the server's model list): free / in plan / pay as you go /
  /// benefit card. Null when the server does not send it (open-source server) or the value is not known.
  final LlmModelBillingType? billingType;

  /// Name of the benefit card that serves the model (`cardName`); it is the only identifier of a card.
  /// Only sent for a benefit card model, null otherwise.
  final String? cardName;

  /// Chinese / English name of the plan that includes the model (`planNameZh` / `planNameEn`).
  /// Only sent for free and in-plan models, null otherwise.
  final String? planNameZh;
  final String? planNameEn;

  const RemoteModelDto({
    required this.id,
    required this.name,
    this.alias = '',
    this.task = 'chat',
    this.modelEndpoints = const [],
    this.input = const [],
    this.output = const [],
    this.capabilities = const RemoteModelCapabilitiesDto(),
    this.contextWindowSize,
    this.maxOutputTokens,
    this.isRemote = true,
    this.isCustom = false,
    this.apiKey,
    this.billingType,
    this.cardName,
    this.planNameZh,
    this.planNameEn,
  });

  factory RemoteModelDto.fromJson(Map<String, dynamic> json) {
    final id = _readString(json['id']);
    if (id.isEmpty) {
      throw FormatException('Remote model is missing id');
    }

    final name = _readString(json['name']);
    final alias = _readString(json['alias']);
    final task = _readString(json['task']).isEmpty ? 'chat' : _readString(json['task']);

    return RemoteModelDto(
      id: id,
      name: name.isNotEmpty ? name : (alias.isNotEmpty ? alias : id),
      alias: alias.isNotEmpty ? alias : name,
      task: task,
      modelEndpoints: readModelEndpoints(json),
      input: _readStringList(json['input']),
      output: _readStringList(json['output']),
      capabilities: RemoteModelCapabilitiesDto.fromJson(json['capabilities']),
      contextWindowSize: _readPositiveInt(json['contextWindowSize']),
      maxOutputTokens: _readPositiveInt(json['maxOutputTokens']),
      isRemote: json['isRemote'] as bool? ?? true,
      isCustom: json['isCustom'] as bool? ?? false,
      apiKey: _readNullableString(json['apiKey']),
      billingType: LlmModelBillingType.tryParse(_readNullableString(json['billingType'])),
      cardName: _readNullableString(json['cardName']),
      planNameZh: _readNullableString(json['planNameZh']),
      planNameEn: _readNullableString(json['planNameEn']),
    );
  }

  /// Parse the model list from the API root node (supports a bare array or a `{ data: [...] }` wrapper)
  static List<RemoteModelDto> listFromResponseBody(dynamic decoded) {
    final List<dynamic> rawList;
    if (decoded is List) {
      rawList = decoded;
    } else if (decoded is Map<String, dynamic>) {
      final data = decoded['data'];
      if (data is List) {
        rawList = data;
      } else {
        throw FormatException('Invalid remote model response: missing data array');
      }
    } else {
      throw FormatException('Invalid remote model response');
    }

    return rawList
        .whereType<Map<String, dynamic>>()
        .map(RemoteModelDto.fromJson)
        .toList();
  }

  /// Reads the declared protocol paths of a model record.
  ///
  /// `modelEndpoints` is the current field. `endpointProtocol` is read whenever it gives no path, which also covers
  /// a server that sends both and leaves `modelEndpoints` empty. The server keeps the paths of a model as a list,
  /// so `endpointProtocol` may be a single path (the old gateway shape) or a list of paths.
  static List<String> readModelEndpoints(Map<String, dynamic> json) {
    final declared = _readPaths(json['modelEndpoints']);
    return declared.isNotEmpty ? declared : _readPaths(json['endpointProtocol']);
  }

  /// The paths in [value], which is one path or a list of them: blanks and anything that is not a string are
  /// dropped, duplicates are removed and the order is kept.
  static List<String> _readPaths(dynamic value) {
    final raw = value is List ? value : [value];
    return raw
        .whereType<String>()
        .map((path) => path.trim())
        .where((path) => path.isNotEmpty)
        .toSet()
        .toList(growable: false);
  }

  static String _readString(dynamic value) {
    if (value == null) return '';
    if (value is String) return value.trim();
    return value.toString().trim();
  }

  static String? _readNullableString(dynamic value) {
    final s = _readString(value);
    return s.isEmpty ? null : s;
  }

  static List<String> _readStringList(dynamic value) {
    if (value is! List) return const [];
    return value
        .map(_readString)
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
  }

  static int? _readPositiveInt(dynamic value) {
    if (value == null) return null;
    final n = value is int ? value : int.tryParse(value.toString());
    if (n == null || n <= 0) return null;
    return n;
  }
}
