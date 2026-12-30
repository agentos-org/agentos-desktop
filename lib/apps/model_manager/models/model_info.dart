import 'package:get/get.dart';
import 'package:agentos_api/agentos_api.dart' show LlmModelBillingType;
import 'package:agentos_runtime/agentos_runtime.dart' hide RuntimeTrString;
import '../../../services/remote/model/remote_model_dto.dart';

/// Model information (extended version)
class ModelInfo {
  final String id;
  final String name;
  final String displayName;  // Display name (without the quantization suffix)
  final String alias;        // API alias
  final String description;
  final String descriptionZh;
  final String size;
  final double sizeGB;       // Main model size (GB)
  final String parameters;
  final String quantization;
  final String? downloadUrl;

  /// Model task type (replaces the old `type`; the `type` field of the same name is kept for backward compatibility)
  final ModelTask task;

  /// Provider (such as Alibaba / OpenAI / Meta / 'remote' / 'local')
  final String provider;

  /// ModelKit endpoint paths declared for this model record.
  final List<String> modelEndpoints;
  final String? adapterSettings;

  /// Input modalities
  final List<Modality> inputModalities;

  /// Output modalities
  final List<Modality> outputModalities;

  /// Model capabilities (orthogonal capabilities such as tool_call / stream)
  final ModelCapabilities capabilities;

  /// Compatible with the old field: `type` is equivalent to [task]
  ModelTask get type => task;

  /// Whether it has visual understanding capability.
  ///
  /// Determined by whether [inputModalities] contains [Modality.image] or [Modality.video]
  bool get hasVision =>
      inputModalities.contains(Modality.image) ||
      inputModalities.contains(Modality.video);

  /// Whether to show the input modality tags (text / image, etc.) on the model card.
  ///
  /// The input modalities of chat and decision vary by model (for example the multimodal decision model Clef supports image-and-text input),
  /// and need to be shown. Media generation models can also accept reference
  /// inputs such as images or audio.
  bool get showsInputModalities =>
      task == ModelTask.chat ||
      task == ModelTask.realtime ||
      task == ModelTask.decision ||
      task.isMediaGeneration;

  /// Maximum context length (--ctx-size for local models, the context window size for remote models); null means the default is used.
  ///
  /// Default: 8192 for chat models with vision capability, 4096 for the rest.
  int? contextSize;

  /// Default context length: 8192 for vision models, 4096 for the rest
  int get defaultContextSize => hasVision ? 8192 : 4096;

  /// Effective context length (the value set manually by the user first, otherwise the default)
  int get effectiveContextSize => contextSize ?? defaultContextSize;

  /// Maximum output tokens per request (external field name maxOutputTokens, corresponding to the platform's maxTokens).
  ///
  /// Only meaningful for chat models: embedding / asr / tts / decision do not generate text,
  /// so it is null and not returned externally.
  ///
  /// - local built-in chat models: from the model configuration file `max_output_tokens` (as an upper bound;
  ///   the external value takes the smaller of it and the default derived from the current context), user setting is not supported for now;
  /// - platform remote / app models: from the API response or registration request; when unset, the external value falls back to the context length;
  /// - custom remote chat models: the form defaults to the same value as the maximum context length, and follows the context when not set manually;
  ///   non-chat tasks do not show this input and save null.
  final int? maxOutputTokens;

  /// Maximum output tokens as shown to the user (and as API clients see it through the gateway).
  ///
  /// Only chat models generate text, so any other task returns null. For a chat model it is [maxOutputTokens],
  /// falling back to [contextSize] when it is not set; null only when the context length is unknown as well.
  int? get displayMaxOutputTokens =>
      task == ModelTask.chat ? (maxOutputTokens ?? contextSize) : null;

  // mmproj information of a VLM model
  final String? mmprojUrl;
  final double? mmprojSizeGB;

  // vocoder information of a TTS model
  final String? vocoderUrl;
  final double? vocoderSizeGB;

  // External per-layer embedding (PLE / "engram") table of a model shipped as "weights + table"
  // (such as the unsloth Qwen4 GGUFs). Downloaded next to the model and passed to llama-server with --ple.
  final String? pleUrl;
  final double? pleSizeGB;

  /// Local mmproj file path explicitly specified by the user in the "Import model" dialog.
  /// Built-in / downloaded models do not use this field (they rely on [mmprojUrl] + the conventional path).
  String? localMmprojPath;

  /// Local vocoder file path explicitly specified by the user in the "Import model" dialog.
  /// Built-in / downloaded models do not use this field (they rely on [vocoderUrl] + the conventional path).
  String? localVocoderPath;

  // State fields
  bool isDownloaded;
  double downloadProgress;
  bool isRunning;
  bool isStarting;  // Starting
  String? localPath;
  int? actualSizeBytes;
  DownloadState downloadState;  // Download state

  // Remote model fields
  final bool isRemote;
  String? baseUrl;
  String? apiKey;
  double? temperature;

  /// How this platform model is billed (free / in plan / pay as you go / benefit card), as the server's model list
  /// reports it in `billingType`; null when unknown (open-source server, or a value this version does not know).
  ///
  /// [name] and [alias] stay the plain model values, so a benefit card model can be told apart from a same-named
  /// plan model only through the billing fields.
  final LlmModelBillingType? billingType;

  /// Name of the benefit card this platform model is served through; the card is identified by it.
  /// Only set for a benefit card model.
  final String? cardName;

  /// Chinese / English name of the plan that includes this platform model; only set for free and in-plan models.
  final String? planNameZh;
  final String? planNameEn;

  /// Whether this model is served through a benefit card.
  bool get isBenefitCard => billingType == LlmModelBillingType.benefitCard;

  /// Plan name in the current language, falling back to the other language; null when the server sent none.
  String? get localizedPlanName {
    final isZh = Get.locale?.languageCode == 'zh';
    final primary = isZh ? planNameZh : planNameEn;
    final fallback = isZh ? planNameEn : planNameZh;
    if (primary != null && primary.isNotEmpty) return primary;
    if (fallback != null && fallback.isNotEmpty) return fallback;
    return null;
  }

  // Third-party app model fields
  final bool isAppModel;
  final String? appBundleId;
  final String? appName;

  /// Group key of the app an app model belongs to: bundleId first, falling back to the app name when missing.
  ///
  /// Collapse / enable-disable / delete of a whole app are all located through it, so apps with the same name but different bundleIds are not merged.
  String get appGroupKey {
    final bundleId = appBundleId?.trim() ?? '';
    return bundleId.isNotEmpty ? bundleId : (appName?.trim() ?? '');
  }

  /// Display name of the app an app model belongs to: the app name first, falling back to bundleId when missing; an empty string when both are missing.
  String get appLabel {
    final name = appName?.trim() ?? '';
    return name.isNotEmpty ? name : (appBundleId?.trim() ?? '');
  }

  /// Whether it is disabled (a disabled model is not registered to DesktopServiceLocator)
  bool isDisabled;

  /// Return the localized description according to the current language
  String get localizedDescription {
    final locale = Get.locale;
    if (locale != null && locale.languageCode == 'zh') {
      return descriptionZh.isNotEmpty ? descriptionZh : description;
    }
    return description.isNotEmpty ? description : descriptionZh;
  }

  ModelInfo({
    required this.id,
    required this.name,
    String? displayName,
    String? alias,
    required this.description,
    this.descriptionZh = '',
    required this.size,
    this.sizeGB = 0,
    required this.parameters,
    this.quantization = 'Q4_K_M',
    this.downloadUrl,
    ModelTask? task,
    this.provider = '',
    List<String> modelEndpoints = const [],
    this.adapterSettings,
    this.inputModalities = const [Modality.text],
    this.outputModalities = const [Modality.text],
    this.capabilities = const ModelCapabilities(),
    this.mmprojUrl,
    this.mmprojSizeGB,
    this.vocoderUrl,
    this.vocoderSizeGB,
    this.pleUrl,
    this.pleSizeGB,
    this.localMmprojPath,
    this.localVocoderPath,
    this.isDownloaded = false,
    this.downloadProgress = 0.0,
    this.isRunning = false,
    this.isStarting = false,
    this.localPath,
    this.actualSizeBytes,
    this.downloadState = DownloadState.idle,
    this.contextSize,
    this.maxOutputTokens,
    this.isRemote = false,
    this.baseUrl,
    this.apiKey,
    this.temperature,
    this.billingType,
    this.cardName,
    this.planNameZh,
    this.planNameEn,
    this.isAppModel = false,
    this.appBundleId,
    this.appName,
    this.isDisabled = false,
  }) : task = task ?? ModelTask.chat,
       modelEndpoints = List.unmodifiable(modelEndpoints),
       displayName = displayName ?? name,
       alias = alias ?? name;

  /// Create from ModelSource
  factory ModelInfo.fromSource(ModelSource source) {
    return ModelInfo(
      id: source.id,
      name: source.name,
      displayName: source.displayName,
      alias: source.alias,
      description: source.description,
      descriptionZh: source.descriptionZh,
      size: (source.needsMmproj || source.needsVocoder || source.needsPle)
          ? '${source.totalSizeGB.toStringAsFixed(1)} GB'
          : source.sizeDisplay,
      sizeGB: source.sizeGB,
      parameters: source.parameters,
      quantization: source.quantization,
      downloadUrl: source.downloadUrl,
      task: source.task,
      // System built-in local models are all served through the OpenAI-compatible endpoint of the llama.cpp server,
      // and the provider is always openai_compatible, making sure downstream adapters take the generic path.
      provider: ModelProvider.openaiCompatible,
      inputModalities: source.inputModalities,
      outputModalities: source.outputModalities,
      capabilities: source.capabilities,
      contextSize: source.contextSize,
      maxOutputTokens: source.maxOutputTokens,
      mmprojUrl: source.mmprojUrl,
      mmprojSizeGB: source.mmprojSizeGB,
      vocoderUrl: source.vocoderUrl,
      vocoderSizeGB: source.vocoderSizeGB,
      pleUrl: source.pleUrl,
      pleSizeGB: source.pleSizeGB,
    );
  }
  
  /// Whether an mmproj file is needed (VLM / multimodal embedding models)
  ///
  /// Considers both sources:
  /// - built-in/remote models: [mmprojUrl] is non-empty (the local cache is looked up by modelId at startup)
  /// - imported models: [localMmprojPath] is non-empty (a local file chosen by the user in the import dialog)
  bool get needsMmproj =>
      (mmprojUrl != null && mmprojUrl!.isNotEmpty) ||
      (localMmprojPath != null && localMmprojPath!.isNotEmpty);

  /// Whether a vocoder file is needed (TTS models)
  ///
  /// Same as [needsMmproj]: built-in models use [vocoderUrl], imported models use [localVocoderPath].
  bool get needsVocoder =>
      (vocoderUrl != null && vocoderUrl!.isNotEmpty) ||
      (localVocoderPath != null && localVocoderPath!.isNotEmpty);

  /// Whether an external PLE (engram) table is needed (models shipped as "weights + table")
  ///
  /// Only built-in/remote models carry [pleUrl]; the table is downloaded together with the main model.
  bool get needsPle => pleUrl != null && pleUrl!.isNotEmpty;
  
  /// Whether it is downloading
  bool get isDownloading => downloadState == DownloadState.downloading;
  
  /// Whether it is paused
  bool get isPaused => downloadState == DownloadState.paused;
  
  /// Whether it can be paused
  bool get canPause => downloadState == DownloadState.downloading;
  
  /// Whether it can be resumed
  bool get canResume => downloadState == DownloadState.paused;
  
  /// Whether it can be cancelled
  bool get canCancel => downloadState == DownloadState.downloading || 
                        downloadState == DownloadState.paused;

  /// Create from remote model JSON
  factory ModelInfo.fromRemoteJson(Map<String, dynamic> json) {
    // Old versions may still put the vision capability in capabilities.vision, while the new version expresses it through input.
    final capabilitiesJson = json['capabilities'] as Map<String, dynamic>?;
    final legacyVision = ModelCapabilities.readLegacyVision(capabilitiesJson);
    final inputs = _parseModalities(json['input'] as List<dynamic>?);
    final mergedInputs = legacyVision && !inputs.contains(Modality.image)
        ? [...inputs, Modality.image]
        : inputs;
    final modelEndpoints = RemoteModelDto.readModelEndpoints(json);
    final alias = json['alias'] as String? ?? '';
    final provider = json['provider'] as String?;

    return ModelInfo(
      id: json['id'] as String,
      name: json['name'] as String? ?? json['model'] as String? ?? json['id'] as String,
      alias: alias,
      displayName: modelEndpoints.isNotEmpty && alias.isNotEmpty ? alias : null,
      description: json['description'] as String? ?? '',
      size: '',
      parameters: '',
      quantization: '',
      task: _parseModelType(json['task'] as String? ?? json['type'] as String?),
      modelEndpoints: modelEndpoints,
      adapterSettings: json['adapterSettings'] as String?,
      provider: modelEndpoints.isNotEmpty
          ? provider ?? ''
          : ModelProvider.normalize(
              provider,
              fallback: ModelProvider.openaiCompatible,
            ),
      inputModalities: mergedInputs,
      outputModalities: _parseModalities(json['output'] as List<dynamic>?),
      capabilities: ModelCapabilities.fromJson(capabilitiesJson),
      isRemote: true,
      baseUrl: json['baseUrl'] as String?,
      apiKey: json['apiKey'] as String?,
      temperature: (json['temperature'] as num?)?.toDouble(),
      contextSize: json['contextWindowSize'] as int? ?? json['maxTokens'] as int?,
      maxOutputTokens: json['maxOutputTokens'] as int?,
      isDisabled: json['isDisabled'] as bool? ?? false,
    );
  }

  /// Create from the remote ModelKit DTO
  ///
  /// Field mapping: `task` -> [task]; `input`/`output` -> modalities; `capabilities` -> capability flags;
  /// `contextWindowSize` (>0) -> [contextSize]; `maxOutputTokens` (>0) -> [maxOutputTokens];
  /// `apiKey` passes through.
  ///
  /// [baseUrl] is assembled by the caller from the current logged-in gateway address (not sent by the platform API).
  ///
  /// The billing fields (`billingType`, `cardName`, `planNameZh`, `planNameEn`) are taken from [dto] as the server sent them.
  factory ModelInfo.fromRemoteModelDto(
    RemoteModelDto dto, {
    String? baseUrl,
  }) {
    final task = _parseRemoteModelTask(dto.task);
    final caps = dto.capabilities;

    final inputs = _modalitiesFromWire(
      dto.input,
      fallback: _defaultRemoteInputs(
        task,
        vision: caps.vision,
      ),
    );
    final outputs = _modalitiesFromWire(
      dto.output,
      fallback: _defaultRemoteOutputs(task),
    );

    return ModelInfo(
      id: dto.id,
      name: dto.name,
      displayName: dto.name,
      alias: dto.alias.trim().isNotEmpty ? dto.alias.trim() : dto.name,
      // A system model never carries a description, whatever the server sends.
      description: '',
      size: '',
      parameters: '',
      quantization: '',
      task: task,
      provider: ModelProvider.openaiCompatible,
      modelEndpoints: dto.modelEndpoints,
      inputModalities: inputs,
      outputModalities: outputs,
      capabilities: ModelCapabilities(
        stream: caps.stream,
        toolCall: caps.toolCall,
        reasoning: caps.reasoning,
      ),
      isRemote: dto.isRemote,
      baseUrl: baseUrl,
      apiKey: dto.apiKey,
      temperature: null,
      billingType: dto.billingType,
      cardName: dto.cardName,
      planNameZh: dto.planNameZh,
      planNameEn: dto.planNameEn,
      contextSize: dto.contextWindowSize,
      maxOutputTokens: dto.maxOutputTokens,
    );
  }

  static ModelTask _parseRemoteModelTask(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'embedding':
        return ModelTask.embedding;
      case 'asr':
        return ModelTask.asr;
      case 'tts':
        return ModelTask.tts;
      case 'decision':
        return ModelTask.decision;
      case 'image':
        return ModelTask.image;
      case 'video':
        return ModelTask.video;
      case 'music':
        return ModelTask.music;
      case 'realtime':
        return ModelTask.realtime;
      case 'chat':
      default:
        return ModelTask.chat;
    }
  }

  static List<Modality> _modalitiesFromWire(
    List<String> wire, {
    required List<Modality> fallback,
  }) {
    if (wire.isEmpty) return fallback;
    final parsed = wire
        .map(Modality.fromString)
        .whereType<Modality>()
        .toList(growable: false);
    return parsed.isEmpty ? fallback : parsed;
  }

  /// Infer the default input modalities from the remote model's [task] and the vision flag
  static List<Modality> _defaultRemoteInputs(
    ModelTask task, {
    bool vision = false,
  }) {
    switch (task) {
      case ModelTask.chat:
        return vision
            ? const [Modality.text, Modality.image]
            : const [Modality.text];
      case ModelTask.realtime:
        return [Modality.text, Modality.audio, if (vision) Modality.image];
      case ModelTask.embedding:
      case ModelTask.image:
      case ModelTask.video:
      case ModelTask.music:
        return const [Modality.text];
      case ModelTask.asr:
        return const [Modality.audio];
      case ModelTask.tts:
        return const [Modality.text];
      case ModelTask.decision:
        return vision
            ? const [Modality.text, Modality.image]
            : const [Modality.text];
    }
  }

  /// Infer the default output modalities from the remote model's [task]
  static List<Modality> _defaultRemoteOutputs(ModelTask task) {
    switch (task) {
      case ModelTask.realtime:
        return const [Modality.text, Modality.audio];
      case ModelTask.chat:
      case ModelTask.embedding:
      case ModelTask.asr:
        return const [Modality.text];
      case ModelTask.tts:
        return const [Modality.audio];
      case ModelTask.decision:
        return const [Modality.decisions];
      case ModelTask.image:
      case ModelTask.video:
      case ModelTask.music:
        return [task.mediaOutput!];
    }
  }

  /// Restore from a Hive persistent record (remote / custom remote model)
  ///
  /// [keepDescription] is `false` when restoring the platform (system) model cache: a cache written by an older
  /// version may still hold a description, which a system model must not have. Custom models keep theirs.
  factory ModelInfo.fromRemoteRecord(
    RemoteModelRecord r, {
    bool keepDescription = true,
  }) {
    return ModelInfo(
      id: r.id,
      name: r.name,
      alias: r.alias,
      displayName:
          keepDescription && r.modelEndpoints.isNotEmpty && r.alias.isNotEmpty
          ? r.alias
          : null,
      description: keepDescription ? r.description : '',
      size: '',
      parameters: '',
      quantization: '',
      task: r.task,
      provider: r.modelEndpoints.isEmpty
          ? ModelProvider.normalize(r.provider)
          : r.provider,
      modelEndpoints: r.modelEndpoints,
      adapterSettings: r.adapterSettings,
      inputModalities: r.inputModalities,
      outputModalities: r.outputModalities,
      capabilities: r.capabilities,
      isRemote: true,
      baseUrl: r.baseUrl,
      apiKey: r.apiKey,
      temperature: r.temperature,
      billingType: r.billingType,
      cardName: r.cardName,
      planNameZh: r.planNameZh,
      planNameEn: r.planNameEn,
      contextSize: r.contextSize,
      maxOutputTokens: r.maxOutputTokens,
      isDisabled: r.isDisabled,
    );
  }

  /// Restore from a third-party app model persistent record
  factory ModelInfo.fromAppModelRecord(AppModelRecord r) {
    return ModelInfo(
      id: r.id,
      name: r.name,
      alias: r.alias,
      description: r.description,
      size: '',
      parameters: '',
      quantization: '',
      task: r.task,
      provider: r.modelEndpoints.isEmpty
          ? ModelProvider.normalize(r.provider)
          : r.provider,
      modelEndpoints: r.modelEndpoints,
      adapterSettings: r.adapterSettings,
      displayName: r.modelEndpoints.isNotEmpty && r.alias.isNotEmpty
          ? r.alias
          : null,
      inputModalities: r.inputModalities,
      outputModalities: r.outputModalities,
      capabilities: r.capabilities,
      isRemote: true,
      baseUrl: r.baseUrl,
      apiKey: r.apiKey,
      contextSize: r.contextSize,
      maxOutputTokens: r.maxOutputTokens,
      isDisabled: r.isDisabled,
      isAppModel: true,
      appBundleId: r.appBundleId,
      appName: r.appName,
    );
  }

  /// Convert to a third-party app model persistent record
  AppModelRecord toAppModelRecord() {
    return AppModelRecord(
      id: id,
      name: name,
      alias: alias,
      description: description,
      task: task,
      provider: provider,
      modelEndpoints: modelEndpoints,
      adapterSettings: adapterSettings,
      inputModalities: inputModalities,
      outputModalities: outputModalities,
      capabilities: capabilities,
      baseUrl: baseUrl,
      apiKey: apiKey,
      contextSize: contextSize,
      maxOutputTokens: maxOutputTokens,
      isDisabled: isDisabled,
      appBundleId: appBundleId ?? '',
      appName: appName ?? '',
    );
  }

  /// Convert to a Hive persistent record
  RemoteModelRecord toRemoteRecord() {
    return RemoteModelRecord(
      id: id,
      modelEndpoints: modelEndpoints,
      adapterSettings: adapterSettings,
      name: name,
      alias: alias,
      description: description,
      task: task,
      provider: provider,
      inputModalities: inputModalities,
      outputModalities: outputModalities,
      capabilities: capabilities,
      baseUrl: baseUrl,
      apiKey: apiKey,
      temperature: temperature,
      contextSize: contextSize,
      maxOutputTokens: maxOutputTokens,
      isDisabled: isDisabled,
      billingType: billingType,
      cardName: cardName,
      planNameZh: planNameZh,
      planNameEn: planNameEn,
    );
  }

  /// Convert to remote model JSON
  Map<String, dynamic> toRemoteJson() {
    return {
      'id': id,
      'name': name,
      'alias': alias,
      'description': description,
      'task': task.name,
      // Also write the old `type` field to stay compatible with reads by old versions
      'type': task.name,
      'provider': provider,
      'modelEndpoints': modelEndpoints,
      if (adapterSettings != null) 'adapterSettings': adapterSettings,
      'input': inputModalities.map((m) => m.value).toList(),
      'output': outputModalities.map((m) => m.value).toList(),
      'capabilities': {
        ...capabilities.toJson(),
        // Write the derived vision field for readers of old versions (kept backward compatible).
        'vision': hasVision,
      },
      'baseUrl': baseUrl,
      'apiKey': apiKey,
      'temperature': temperature,
      'contextWindowSize': contextSize,
      'maxOutputTokens': maxOutputTokens,
      'isDisabled': isDisabled,
    };
  }

  /// Parse the modality list
  static List<Modality> _parseModalities(List<dynamic>? list) {
    if (list == null || list.isEmpty) return const [Modality.text];
    return list
        .map((e) => Modality.fromString(e as String?))
        .whereType<Modality>()
        .toList();
  }

  /// Parse the model type from the local/JSON configuration (enum name string)
  static ModelTask _parseModelType(String? typeStr) {
    if (typeStr == null) return ModelTask.chat;
    switch (typeStr) {
      case 'textGeneration':
        return ModelTask.chat;
      case 'embedding':
        return ModelTask.embedding;
      case 'imageTextToText':
        return ModelTask.chat;
      case 'textToSpeech':
        return ModelTask.tts;
      case 'audioTextToText':
        return ModelTask.asr;
      case 'decision':
        return ModelTask.decision;
      case 'image':
        return ModelTask.image;
      case 'video':
        return ModelTask.video;
      case 'music':
        return ModelTask.music;
      case 'realtime':
        return ModelTask.realtime;
      default:
        return ModelTask.chat;
    }
  }
}

String modelVendorLabel(String id) => switch (id) {
  'openai_compatible' => 'modelGenericCompatible'.tr,
  'jev' => 'Jev',
  'qwen' => 'vendorQwen'.tr,
  'doubao' => 'vendorDoubao'.tr,
  'hunyuan' => 'vendorHunyuan'.tr,
  'agnes' => 'Agnes AI',
  'kling' => 'vendorKling'.tr,
  'vidu' => 'Vidu',
  'comfyui' => 'ComfyUI',
  'elevenlabs' => 'ElevenLabs',
  'acestep' => 'ACE-Step',
  'mureka' => 'Mureka',
  'lyria' => 'Google Lyria',
  'minimax-local' => 'MiniMax Music 3 (Local)',
  'stable-audio-3' => 'Stable Audio 3',
  'local-qwen-image' => 'Local Qwen Image',
  'local-bonsai-image' => 'Local Bonsai Image',
  'local-minimax-h3' => 'Local MiniMax H3',
  'yue2' => 'YuE2',
  'magenta-rt2' => 'Magenta RealTime 2',
  _ => ModelProvider.all.contains(id) ? ModelProvider.displayName(id) : id,
};
