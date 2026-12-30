import 'dart:convert';

import 'package:agentos_api/agentos_api.dart' show CustomModelEndpoint;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:agentos_runtime/agentos_runtime.dart' hide RuntimeTrString;

import '../../../services/system/notification_service.dart';
import '../controllers/model_manager_controller.dart';
import '../models/model_info.dart';
import '../models/model_task_groups.dart';
import 'apple_dialog_widgets.dart';
import 'delete_confirm_dialog.dart';
import 'model_group_widgets.dart' show ModelDescriptionTooltip;
import 'model_spec_line.dart';
import 'model_task_chip.dart';
import 'model_form_dropdown.dart';

/// Lists manually configured remote models by task.
class CustomRemoteModelsView extends StatelessWidget {
  const CustomRemoteModelsView({super.key});

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final controller = Get.find<ModelManagerController>();
      final models = controller.customRemoteModels;

      if (models.isEmpty) {
        return Align(
          alignment: const Alignment(0, -0.3),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.cloud_off_rounded,
                size: 72,
                color: Colors.grey.shade300,
              ),
              const SizedBox(height: 20),
              Text(
                'noCustomRemoteModels'.tr,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w500,
                  color: Colors.grey.shade600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'addRemoteModelHint'.tr,
                style: TextStyle(fontSize: 14, color: Colors.grey.shade500),
              ),
            ],
          ),
        );
      }

      final sections = groupModelsByTask(models);

      return ListView.builder(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        itemCount: sections.length,
        itemBuilder: (context, index) {
          final section = sections[index];
          return _CustomModelTypeSection(
            type: section.task,
            models: section.models,
          );
        },
      );
    });
  }
}

class _CustomModelTypeSection extends StatelessWidget {
  final ModelTask type;
  final List<ModelInfo> models;

  const _CustomModelTypeSection({required this.type, required this.models});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 12),
          child: ModelTaskChip(task: type),
        ),
        ...models.map((model) => _CustomModelCard(model: model)),
        const SizedBox(height: 8),
      ],
    );
  }
}

class _CustomModelCard extends StatelessWidget {
  final ModelInfo model;

  const _CustomModelCard({required this.model});

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<ModelManagerController>();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final titleColor = isDark ? Colors.white : null;

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.transparent, width: 2),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withValues(alpha: 0.3)
                : Colors.black.withValues(alpha: 0.04),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Colors
                      .primaries[model.id.hashCode % Colors.primaries.length]
                      .shade400,
                  Colors
                      .primaries[(model.id.hashCode + 5) %
                          Colors.primaries.length]
                      .shade600,
                ],
              ),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(
              Icons.cloud_rounded,
              color: Colors.white,
              size: 32,
            ),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 10,
                  runSpacing: 4,
                  children: [
                    // The description (the note of the model) shows here, once the mouse has rested on the name.
                    ModelDescriptionTooltip(
                      description: model.description,
                      child: Text(
                        model.displayName,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          color: titleColor,
                        ),
                      ),
                    ),
                    if (model.showsInputModalities)
                      ...model.inputModalities.map(
                        (m) => ModalityChip(modality: m),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                // The alias, then the context length, maximum output length and API protocol on the same
                // line, as on the platform rows; they wrap below the alias when the card is narrow.
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: kModelSpecSpacing,
                  runSpacing: 2,
                  children: [
                    if (model.alias.isNotEmpty &&
                        (model.modelEndpoints.isEmpty ||
                            model.alias != model.name))
                      Text(
                        model.modelEndpoints.isNotEmpty
                            ? model.name
                            : model.alias,
                        style: TextStyle(
                          fontSize: 13,
                          color:
                              titleColor?.withValues(alpha: 0.7) ??
                              Colors.black87,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ...modelSpecItems(context, model),
                  ],
                ),
              ],
            ),
          ),
          if (model.type == ModelTask.realtime)
            IconButton(
              tooltip: 'apiDocs'.tr,
              icon: const Icon(Icons.api_rounded),
              onPressed: () => controller.openApiDocs(model),
            ),
          Obx(() {
            final idx = controller.customRemoteModels.indexWhere(
              (m) => m.id == model.id,
            );
            final disabled = idx != -1
                ? controller.customRemoteModels[idx].isDisabled
                : model.isDisabled;
            return SizedBox(
              height: 28,
              width: 44,
              child: FittedBox(
                fit: BoxFit.contain,
                child: Switch(
                  value: !disabled,
                  activeTrackColor: const Color(0xFF34C759),
                  onChanged: (_) =>
                      controller.toggleCustomRemoteModelDisabled(model.id),
                ),
              ),
            );
          }),
          const SizedBox(width: 12),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                onPressed: () =>
                    showCustomRemoteModelFormDialog(existingModel: model),
                icon: const Icon(Icons.edit_outlined),
                color: isDark ? Colors.grey.shade500 : Colors.grey.shade400,
                style: IconButton.styleFrom(
                  backgroundColor: isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : Colors.grey.shade100,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                onPressed: () => _showDeleteConfirm(controller, model),
                icon: const Icon(Icons.delete_outline_rounded),
                color: isDark ? Colors.grey.shade500 : Colors.grey.shade400,
                style: IconButton.styleFrom(
                  backgroundColor: isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : Colors.grey.shade100,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _showDeleteConfirm(
    ModelManagerController controller,
    ModelInfo model,
  ) async {
    final confirmed = await showDeleteConfirmDialog(
      title: 'confirmDeleteModel'.tr,
      message: 'confirmDeleteRemoteModel'.trParams({'name': model.displayName}),
    );

    if (confirmed) {
      controller.deleteCustomRemoteModel(model.id);
    }
  }
}

/// Show the add/edit form dialog of custom remote models (Apple iOS style, visually consistent with [ImportModelConfigDialog])
void showCustomRemoteModelFormDialog({ModelInfo? existingModel}) {
  Get.dialog(
    _CustomRemoteModelFormDialog(existingModel: existingModel),
    barrierDismissible: false,
  );
}

/// Configures the upstream model and the endpoint exposed by ModelKit.
class _CustomRemoteModelFormDialog extends StatefulWidget {
  final ModelInfo? existingModel;

  const _CustomRemoteModelFormDialog({this.existingModel});

  @override
  State<_CustomRemoteModelFormDialog> createState() =>
      _CustomRemoteModelFormDialogState();
}

class _CustomRemoteModelFormDialogState
    extends State<_CustomRemoteModelFormDialog> {
  late final TextEditingController _aliasCtrl;
  late final TextEditingController _descriptionCtrl;
  late final TextEditingController _baseUrlCtrl;
  late final TextEditingController _modelCtrl;
  late final TextEditingController _apiKeyCtrl;
  late final TextEditingController _contextSizeCtrl;
  late final TextEditingController _maxOutputTokensCtrl;
  late final TextEditingController _realtimePathCtrl;
  late final TextEditingController _realtimeRateCtrl;

  /// Whether the user has manually set the maximum output length.
  ///
  /// When false, the maximum output length is linked to the maximum context length; after manual input the link stops,
  /// and clearing the input box restores the link.
  late bool _maxOutputEdited;

  /// Only chat models generate text and have a maximum output length; other tasks do not show this input.
  bool get _showMaxOutput => _task == ModelTask.chat;
  bool get _isRealtime => _task == ModelTask.realtime;
  bool get _isDoubaoRealtime => _isRealtime && _provider == 'doubao';
  bool get _showRealtimeRate =>
      _isRealtime && (_provider == 'qwen' || _provider == 'glm');

  String get _defaultRealtimeBaseUrl =>
      _isRealtime && _provider != 'openai_compatible'
      ? CustomModelEndpoint.realtimeBaseUrlHint(_provider)
      : '';

  late ModelTask _task;
  late List<String> _modelEndpoints;
  Iterable<CustomModelEndpoint> get _knownEndpoints => _modelEndpoints
      .map(CustomModelEndpoint.parse)
      .whereType<CustomModelEndpoint>();
  CustomModelEndpoint? get _endpoint => _knownEndpoints.firstOrNull;
  late String _provider;
  // The API key belongs to the model. Only workflow drafts vary by route.
  final _workflows = <(ModelTask, String), TextEditingController>{};
  TextEditingController get _settingsCtrl =>
      _workflows.putIfAbsent((_task, _provider), TextEditingController.new);
  bool _advanced = false;
  bool _additionalEndpointsExpanded = false;
  final _scrollController = ScrollController();
  String? _error;
  final _routesByTask = <ModelTask, (List<String>, String)>{};
  final _routesByEndpoint = <CustomModelEndpoint, (List<String>, String)>{};

  static const _taskOrder = [
    ModelTask.chat,
    ModelTask.realtime,
    ModelTask.asr,
    ModelTask.tts,
    ModelTask.decision,
    ModelTask.image,
    ModelTask.video,
    ModelTask.music,
    ModelTask.embedding,
  ];

  void _selectEndpoint(CustomModelEndpoint next) {
    final current = _endpoint;
    if (current == next) return;
    if (current != null) {
      _routesByEndpoint[current] = (List.of(_modelEndpoints), _provider);
    }
    final otherPaths = _knownEndpoints.map((endpoint) => endpoint.path).toSet();
    if (otherPaths.remove(next.path)) {
      _modelEndpoints = [next.path, ...otherPaths];
      _error = null;
      return;
    }
    final previous = _routesByEndpoint[next];
    if (previous != null) {
      _modelEndpoints = List.of(previous.$1);
      _selectVendor(previous.$2);
      return;
    }
    final vendor = next.supportsVendor(_provider)
        ? _provider
        : next.vendors.isEmpty
        ? next.fixedVendor
        : '';
    otherPaths.remove(current?.path);
    _modelEndpoints = [
      next.path,
      ...otherPaths.where(
        (path) =>
            CustomModelEndpoint.parse(path)?.supportsVendor(vendor) == true,
      ),
    ];
    _selectVendor(vendor);
  }

  void _selectVendor(String vendor) {
    final wasDoubao = _isDoubaoRealtime;
    _provider = vendor;
    if (_isRealtime && (wasDoubao != _isDoubaoRealtime || _isDoubaoRealtime)) {
      _inputs = {if (!_isDoubaoRealtime) Modality.text, Modality.audio};
      _outputs = {..._inputs};
    }
    _error = null;
  }

  late Set<Modality> _inputs;
  late Set<Modality> _outputs;
  bool _stream = true;
  bool _toolCall = true;
  bool _reasoning = true;

  bool get _isEditing => widget.existingModel != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingModel;
    _aliasCtrl = TextEditingController(text: existing?.alias ?? '');
    _descriptionCtrl = TextEditingController(text: existing?.description ?? '');
    _baseUrlCtrl = TextEditingController(text: existing?.baseUrl ?? '');
    _modelCtrl = TextEditingController(text: existing?.name ?? '');
    _apiKeyCtrl = TextEditingController(text: existing?.apiKey ?? '');
    _contextSizeCtrl = TextEditingController(
      text: (existing?.contextSize ?? 4096).toString(),
    );
    // The maximum output length defaults to the same as the maximum context length:
    // - new: 4096, same as the context;
    // - editing and never set (maxOutputTokens is empty): filled with the current context length;
    // - editing and a value exists: keep the existing value, treated as set by the user, and no longer linked.
    _maxOutputEdited = existing?.maxOutputTokens != null;
    _maxOutputTokensCtrl = TextEditingController(
      text: existing?.maxOutputTokens?.toString() ?? _contextSizeCtrl.text,
    );
    _task = existing?.type ?? ModelTask.chat;
    _modelEndpoints = existing == null
        ? [CustomModelEndpoint.chat.path]
        : List.of(existing.modelEndpoints);
    _provider = existing?.provider ?? ModelProvider.openaiCompatible;
    _realtimePathCtrl = TextEditingController();
    _realtimeRateCtrl = TextEditingController();
    if (existing?.adapterSettings case final String settings) {
      if (_isRealtime) {
        try {
          final options = jsonDecode(settings);
          if (options is Map) {
            _realtimePathCtrl.text = options['endpoint']?.toString() ?? '';
            _realtimeRateCtrl.text = options['inputRate']?.toString() ?? '';
          }
        } on FormatException {
          // A saved model can be repaired by entering valid settings here.
        }
      } else {
        _settingsCtrl.text = settings;
      }
    }
    if (existing != null) {
      _inputs = existing.inputModalities.toSet();
      _outputs = existing.outputModalities.toSet();
      _stream = existing.capabilities.stream;
      _toolCall = existing.capabilities.toolCall;
      _reasoning = existing.capabilities.reasoning;
      if (_inputs.isEmpty) _inputs = {Modality.text};
    } else {
      _applyTaskDefaults(_task);
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _realtimePathCtrl.dispose();
    _realtimeRateCtrl.dispose();
    for (final controller in _workflows.values) {
      controller.dispose();
    }
    _aliasCtrl.dispose();
    _descriptionCtrl.dispose();
    _baseUrlCtrl.dispose();
    _modelCtrl.dispose();
    _apiKeyCtrl.dispose();
    _contextSizeCtrl.dispose();
    _maxOutputTokensCtrl.dispose();
    super.dispose();
  }

  /// Parse a positive integer; an empty string, non-numeric input or <= 0 returns null.
  int? _parsePositiveInt(String text) {
    final value = int.tryParse(text.trim());
    return (value == null || value <= 0) ? null : value;
  }

  /// The maximum context length was modified by the user: follows along when the maximum output length has not been set manually.
  void _onContextSizeChanged(String text) {
    if (_maxOutputEdited) return;
    _maxOutputTokensCtrl.text = text;
  }

  /// The maximum output length was modified by the user: non-empty is treated as manually set; clearing it restores following the context length
  /// (not backfilled immediately, to avoid interrupting the user while deleting and retyping character by character; an empty value falls back to the context length on submit).
  void _onMaxOutputChanged(String text) {
    _maxOutputEdited = text.trim().isNotEmpty;
  }

  /// Task defaults consistent with the import local model dialog
  void _applyTaskDefaults(ModelTask task) {
    switch (task) {
      case ModelTask.chat:
        _inputs = {Modality.text};
        _outputs = {Modality.text};
        _stream = true;
        _toolCall = true;
        _reasoning = true;
        break;
      case ModelTask.realtime:
        _inputs = {Modality.text, Modality.audio};
        _outputs = {Modality.text, Modality.audio};
        _stream = true;
        _toolCall = false;
        _reasoning = false;
        break;
      case ModelTask.embedding:
        _inputs = {Modality.text};
        _outputs = const <Modality>{};
        _stream = false;
        _toolCall = false;
        _reasoning = true;
        break;
      case ModelTask.asr:
        _inputs = {Modality.audio};
        _outputs = {Modality.text};
        _stream = true;
        _toolCall = false;
        _reasoning = true;
        break;
      case ModelTask.tts:
        _inputs = {Modality.text};
        _outputs = {Modality.audio};
        _stream = true;
        _toolCall = false;
        _reasoning = true;
        break;
      case ModelTask.decision:
        // Decision model (/v1/systemone): one forward pass returns probabilities, and streaming/tool calls/thinking are not supported
        _inputs = {Modality.text};
        _outputs = {Modality.decisions};
        _stream = false;
        _toolCall = false;
        _reasoning = false;
        break;
      case ModelTask.image:
      case ModelTask.video:
      case ModelTask.music:
        _inputs = {Modality.text};
        _outputs = {task.mediaOutput!};
        _stream = false;
        _toolCall = false;
        _reasoning = false;
        break;
    }
  }

  bool get _showInputModalities =>
      _showModalitySelectors || _task.isMediaGeneration;

  bool get _showModalitySelectors => _task == ModelTask.chat || _isRealtime;

  /// All external model ids currently in use (local, platform, custom, app, including disabled ones).
  ///
  /// Used when creating a custom model to avoid cross-category conflicts. When the gateway is not ready yet it falls back to the list already loaded by the management page,
  /// in which case platform models can only be compared by server id, which is a best-effort fallback.
  Future<Set<String>> _collectTakenModelIds() async {
    try {
      return await GatewayHost.instance.serviceLocator.collectModelIds();
    } catch (_) {
      final controller = Get.find<ModelManagerController>();
      return {
        for (final m in controller.customRemoteModels) m.id,
        for (final m in controller.remoteModels) m.id,
        for (final m in controller.appModels) m.id,
      };
    }
  }

  Future<void> _submit() async {
    final enteredBaseUrl = _baseUrlCtrl.text.trim();
    final baseUrl = enteredBaseUrl.isEmpty
        ? _defaultRealtimeBaseUrl
        : enteredBaseUrl;
    final modelName = _modelCtrl.text.trim();
    if (baseUrl.isEmpty || modelName.isEmpty) {
      NotificationService.instance.warning(
        'hint'.tr,
        'baseUrlAndModelRequired'.tr,
      );
      return;
    }

    String? adapterSettings;
    if (_endpoint != null) {
      String? error;
      if (!CustomModelEndpoint.validBaseUrl(
        baseUrl,
        allowWebSocket: _isRealtime,
      )) {
        error = _isRealtime
            ? 'modelInvalidRealtimeBaseUrl'.tr
            : 'modelInvalidBaseUrl'.tr;
      } else if (_knownEndpoints.any(
        (endpoint) =>
            endpoint.task != _task.name || !endpoint.supportsVendor(_provider),
      )) {
        error = 'modelSelectVendor'.tr;
      } else if (_isRealtime) {
        final path = _realtimePathCtrl.text.trim();
        final rate = _realtimeRateCtrl.text.trim();
        final settings = {
          if (path.isNotEmpty) 'endpoint': path,
          if (_showRealtimeRate && rate.isNotEmpty)
            'inputRate': int.tryParse(rate),
        };
        if (!CustomModelEndpoint.validRealtimeSettings(settings, _provider)) {
          error = 'modelInvalidRealtimeSettings'.tr;
        } else if (_inputs.isEmpty || _outputs.isEmpty) {
          error = 'modelRealtimeModalitiesRequired'.tr;
        } else if (settings.isNotEmpty) {
          adapterSettings = jsonEncode(settings);
        }
      } else if (CustomModelEndpoint.needsWorkflow(_provider)) {
        try {
          final settings = jsonDecode(_settingsCtrl.text);
          if (!CustomModelEndpoint.validWorkflow(settings)) {
            throw const FormatException();
          }
          adapterSettings = _settingsCtrl.text.trim();
        } on FormatException {
          error = 'modelWorkflowRequired'.tr;
        }
      }
      if (error != null) {
        setState(() => _error = error);
        return;
      }
    }
    final aliasText = _aliasCtrl.text.trim();
    final descriptionText = _descriptionCtrl.text.trim();

    // When editing, keep the original id; when creating, generate an id that does not conflict with any existing model (including other categories).
    final String hashId;
    if (_isEditing) {
      hashId = widget.existingModel!.id;
    } else {
      final taken = await _collectTakenModelIds();
      if (!mounted) return;
      hashId = generateCustomModelId(
        task: _task.name,
        name: modelName,
        baseUrl: baseUrl,
        taken: taken,
      );
    }

    final contextSize = _parsePositiveInt(_contextSizeCtrl.text) ?? 4096;

    final inputs = _inputs.toList()..sort((a, b) => a.index.compareTo(b.index));
    final outputs = _outputs.toList()
      ..sort((a, b) => a.index.compareTo(b.index));

    final modelInfo = ModelInfo(
      id: hashId,
      name: modelName,
      alias: aliasText,
      displayName: _modelEndpoints.isNotEmpty && aliasText.isNotEmpty
          ? aliasText
          : null,
      description: descriptionText,
      descriptionZh: descriptionText,
      size: '',
      parameters: '',
      quantization: '',
      task: _task,
      provider: _provider,
      modelEndpoints: _modelEndpoints,
      adapterSettings: adapterSettings,
      isDisabled: widget.existingModel?.isDisabled ?? false,
      temperature: widget.existingModel?.temperature,
      inputModalities: inputs,
      outputModalities: outputs,
      capabilities: ModelCapabilities(
        stream: _isRealtime || _stream,
        toolCall: _toolCall,
        reasoning: _reasoning,
      ),
      isRemote: true,
      baseUrl: baseUrl,
      apiKey: _apiKeyCtrl.text.trim(),
      contextSize: _task.supportsLocalModel ? contextSize : null,
      // chat: empty or non-positive is treated as unset and falls back to the maximum context length;
      // non-chat tasks do not generate text and do not set a maximum output length.
      maxOutputTokens: _showMaxOutput
          ? (_parsePositiveInt(_maxOutputTokensCtrl.text) ?? contextSize)
          : null,
    );

    final controller = Get.find<ModelManagerController>();
    Get.back();
    if (_isEditing) {
      controller.updateCustomRemoteModel(widget.existingModel!.id, modelInfo);
    } else {
      controller.addCustomRemoteModel(modelInfo);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: EdgeInsets.symmetric(
        horizontal: MediaQuery.sizeOf(context).width < 600 ? 16 : 32,
        vertical: 24,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          return ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 560,
              maxHeight: constraints.maxHeight,
            ),
            child: _buildCard(isDark),
          );
        },
      ),
    );
  }

  Widget _buildCard(bool isDark) {
    return Container(
      decoration: BoxDecoration(
        color: AppleDialogStyle.bgColor(isDark),
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.5 : 0.12),
            blurRadius: 32,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeader(isDark),
          Flexible(
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(context)
                  .copyWith(scrollbars: false),
              child: Scrollbar(
                controller: _scrollController,
                thumbVisibility: _advanced,
                child: _buildBody(isDark),
              ),
            ),
          ),
          _buildFooter(isDark),
        ],
      ),
    );
  }

  Widget _buildHeader(bool isDark) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 22, 24, 16),
      child: Text(
        _isEditing ? 'editCustomModel'.tr : 'addCustomModel'.tr,
        style: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.3,
          color: AppleDialogStyle.labelColor(isDark),
        ),
      ),
    );
  }

  Widget _selectors(bool isDark) {
    final primary = _endpoint;
    final endpoints = CustomModelEndpoint.values
        .where((e) => e.task == _task.name)
        .toList();
    final additional = [
      if (primary != null)
        for (final endpoint in endpoints)
          if (endpoint != primary &&
              (_task == ModelTask.chat || endpoint.supportsVendor(_provider)))
            endpoint,
    ];
    final endpointVendors = primary?.vendors ?? const <String>[];
    final vendors = endpointVendors
        .where(
          (vendor) => _knownEndpoints.every(
            (endpoint) => endpoint.supportsVendor(vendor),
          ),
        )
        .toList();
    final disclosure = additional.isEmpty
        ? null
        : Semantics(
            expanded: _additionalEndpointsExpanded,
            child: IconButton(
              key: const ValueKey('custom-model-additional-toggle'),
              tooltip: 'modelAdditionalEndpoints'.tr,
              onPressed: () => setState(
                () => _additionalEndpointsExpanded =
                    !_additionalEndpointsExpanded,
              ),
              style: IconButton.styleFrom(
                foregroundColor: AppleDialogStyle.secondaryLabel(isDark),
                minimumSize: const Size(28, 36),
                fixedSize: const Size(28, 36),
                padding: EdgeInsets.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              iconSize: 18,
              icon: Icon(
                _additionalEndpointsExpanded
                    ? Icons.expand_less
                    : Icons.expand_more,
              ),
            ),
          );
    final task = ModelFormDropdown<ModelTask>(
      key: const ValueKey('custom-model-task'),
      label: 'modelType'.tr,
      value: _task,
      options: _taskOrder,
      placeholder: '',
      itemLabel: (t) => t.localizedDisplayName,
      onSelected: (t) => setState(() {
        if (_task == t) return;
        _routesByTask[_task] = (List.of(_modelEndpoints), _provider);
        _task = t;
        _applyTaskDefaults(t);
        final previous = _routesByTask[t];
        final first = CustomModelEndpoint.values.firstWhere(
          (e) => e.task == t.name,
        );
        _modelEndpoints = List.of(previous?.$1 ?? [first.path]);
        _selectVendor(
          previous?.$2 ??
              (first.vendors.isEmpty || first == CustomModelEndpoint.realtime
                  ? first.fixedVendor
                  : ''),
        );
      }),
    );
    final protocol = ModelFormDropdown<CustomModelEndpoint>(
      key: const ValueKey('custom-model-protocol'),
      label: 'modelEndpointProtocol'.tr,
      value: primary,
      options: endpoints,
      placeholder: _modelEndpoints.firstOrNull ?? 'modelLegacyRouting'.tr,
      trailing: endpointVendors.isEmpty ? disclosure : null,
      itemLabel: (e) => e.label,
      selectedLabel: (e) => switch (e) {
        CustomModelEndpoint.chat => 'OpenAI Chat',
        CustomModelEndpoint.transcriptions => 'OpenAI Transcriptions',
        CustomModelEndpoint.speech => 'OpenAI Speech',
        _ => e.label,
      },
      itemDetail: (e) => e.path,
      onSelected: (e) => setState(() => _selectEndpoint(e)),
    );
    final vendor = endpointVendors.isNotEmpty
        ? ModelFormDropdown<String>(
            key: const ValueKey('custom-model-vendor'),
            label: 'modelUpstreamVendor'.tr,
            value: vendors.contains(_provider) ? _provider : null,
            options: vendors,
            itemLabel: modelVendorLabel,
            placeholder: 'modelSelectVendor'.tr,
            trailing: disclosure,
            onSelected: (p) => setState(() => _selectVendor(p)),
          )
        : null;
    final fields = LayoutBuilder(
      builder: (context, constraints) {
        final fields = [task, protocol, ?vendor];
        final width =
            constraints.maxWidth / MediaQuery.textScalerOf(context).scale(1);
        if (width >= 438 || width >= 295 && vendor == null) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 3, child: task),
              const SizedBox(width: 8),
              Expanded(flex: 5, child: protocol),
              if (vendor != null) ...[
                const SizedBox(width: 8),
                Expanded(flex: disclosure == null ? 3 : 4, child: vendor),
              ],
            ],
          );
        }
        if (width >= 295) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(flex: 2, child: task),
                  const SizedBox(width: 8),
                  Expanded(flex: 3, child: protocol),
                ],
              ),
              if (vendor != null) ...[const SizedBox(height: 10), vendor],
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final field in fields) ...[
              field,
              if (field != fields.last) const SizedBox(height: 10),
            ],
          ],
        );
      },
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        fields,
        if (_additionalEndpointsExpanded && additional.isNotEmpty)
          _additionalProtocols(isDark, additional),
      ],
    );
  }

  Widget _additionalProtocols(bool isDark, List<CustomModelEndpoint> choices) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'modelAdditionalEndpoints'.tr,
              style: AppleDialogStyle.fieldLabel(isDark).copyWith(fontSize: 11),
            ),
            for (final endpoint in choices)
              CheckboxListTile(
                key: ValueKey('custom-model-additional-${endpoint.path}'),
                title: Text(
                  endpoint.label,
                  style: TextStyle(
                    fontSize: 12,
                    color: AppleDialogStyle.labelColor(isDark),
                  ),
                ),
                value: _modelEndpoints.contains(endpoint.path),
                activeColor: AppleDialogStyle.accent(isDark),
                controlAffinity: ListTileControlAffinity.trailing,
                contentPadding: EdgeInsets.zero,
                dense: true,
                visualDensity: VisualDensity.compact,
                minVerticalPadding: 0,
                minTileHeight: 28,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onChanged: (selected) => setState(() {
                  if (selected == true) {
                    _modelEndpoints.add(endpoint.path);
                  } else {
                    _modelEndpoints.remove(endpoint.path);
                  }
                  _error = null;
                }),
              ),
          ],
        ),
      ),
    );
  }

  Widget _modalityRow(
    String label,
    Set<Modality> selected,
    bool isDark, {
    bool output = false,
  }) {
    final heading = Text(label, style: AppleDialogStyle.fieldLabel(isDark));
    final choices = AppleModalitySelector(
      selected: selected,
      isDark: isDark,
      accentColor: AppleDialogStyle.accent(isDark),
      options: _isRealtime
          ? [
              if (!_isDoubaoRealtime) Modality.text,
              Modality.audio,
              if (!output && !_isDoubaoRealtime) Modality.image,
            ]
          : null,
      onToggle: (m) => setState(() {
        if (_isDoubaoRealtime) return;
        selected.contains(m) ? selected.remove(m) : selected.add(m);
      }),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >=
            MediaQuery.textScalerOf(context).scale(420)) {
          return Row(
            children: [
              SizedBox(width: 100, child: heading),
              Expanded(child: choices),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [heading, const SizedBox(height: 6), choices],
        );
      },
    );
  }

  Widget _buildBody(bool isDark) {
    final labelStyle = AppleDialogStyle.fieldLabel(isDark);
    return SingleChildScrollView(
      controller: _scrollController,
      padding: EdgeInsets.fromLTRB(24, 4, 24, _advanced ? 20 : 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _selectors(isDark),
          const SizedBox(height: 14),
          AppleTextFormField(
            labelStyle: labelStyle,
            controller: _baseUrlCtrl,
            label: 'modelUpstreamBaseUrl'.tr,
            hint: _isRealtime
                ? CustomModelEndpoint.realtimeBaseUrlHint(_provider)
                : 'https://api.example.com',
            isDark: isDark,
            required: _defaultRealtimeBaseUrl.isEmpty,
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final model = AppleTextFormField(
                labelStyle: labelStyle,
                controller: _modelCtrl,
                label: 'modelUpstreamId'.tr,
                hint: 'modelIdHint'.tr,
                isDark: isDark,
                required: true,
              );
              final alias = AppleTextFormField(
                labelStyle: labelStyle,
                controller: _aliasCtrl,
                label: 'modelDisplayName'.tr,
                hint: 'modelDisplayNameHint'.tr,
                isDark: isDark,
              );
              if (constraints.maxWidth < 300) {
                return Column(
                  children: [model, const SizedBox(height: 12), alias],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: model),
                  const SizedBox(width: 12),
                  Expanded(child: alias),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          AppleTextFormField(
            labelStyle: labelStyle,
            controller: _apiKeyCtrl,
            label: 'API Key',
            hint: 'sk-...',
            isDark: isDark,
            obscureText: true,
          ),
          if (CustomModelEndpoint.needsWorkflow(_provider)) ...[
            const SizedBox(height: 12),
            AppleTextFormField(
              labelStyle: labelStyle,
              controller: _settingsCtrl,
              label: 'modelWorkflowSettings'.tr,
              hint: '{"workflow": {...}, "inputs": {"prompt": "6.text"}}',
              isDark: isDark,
              required: true,
              maxLines: 4,
            ),
          ],
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 18),
          Divider(height: 1, color: AppleDialogStyle.separator(isDark)),
          const SizedBox(height: 12),
          Semantics(
            expanded: _advanced,
            child: TextButton(
              key: const ValueKey('custom-model-advanced'),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 10,
                ),
                minimumSize: const Size(0, 40),
                foregroundColor: AppleDialogStyle.labelColor(isDark),
                backgroundColor: Colors.transparent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
              onPressed: () => setState(() => _advanced = !_advanced),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'advancedSettings'.tr,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Icon(
                    _advanced ? Icons.expand_less : Icons.expand_more,
                    size: 17,
                    color: AppleDialogStyle.secondaryLabel(isDark),
                  ),
                ],
              ),
            ),
          ),
          if (_advanced) ...[
            const SizedBox(height: 6),
            AppleTextFormField(
              labelStyle: labelStyle,
              controller: _descriptionCtrl,
              label: 'descriptionLabel'.tr,
              hint: 'descriptionHint'.tr,
              isDark: isDark,
            ),
            if (_isRealtime) ...[
              const SizedBox(height: 12),
              AppleTextFormField(
                labelStyle: labelStyle,
                controller: _realtimePathCtrl,
                label: 'modelRealtimeUpstreamPath'.tr,
                hint: 'modelRealtimeProviderDefault'.tr,
                isDark: isDark,
              ),
              if (_showRealtimeRate) ...[
                const SizedBox(height: 12),
                AppleTextFormField(
                  labelStyle: labelStyle,
                  controller: _realtimeRateCtrl,
                  label: 'modelRealtimeInputRate'.tr,
                  hint: 'modelRealtimeProviderDefault'.tr,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  isDark: isDark,
                ),
              ],
            ],
            if (_task.supportsLocalModel) ...[
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: AppleTextFormField(
                      labelStyle: labelStyle,
                      controller: _contextSizeCtrl,
                      label: 'maxContextLength'.tr,
                      hint: '4096',
                      isDark: isDark,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      onChanged: _onContextSizeChanged,
                    ),
                  ),
                  if (_showMaxOutput) ...[
                    const SizedBox(width: 12),
                    Expanded(
                      child: AppleTextFormField(
                        labelStyle: labelStyle,
                        controller: _maxOutputTokensCtrl,
                        label: 'maxOutputTokens'.tr,
                        hint: '4096',
                        isDark: isDark,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        onChanged: _onMaxOutputChanged,
                      ),
                    ),
                  ],
                ],
              ),
            ],
            if (_showInputModalities) ...[
              const SizedBox(height: 16),
              _modalityRow('importInputModalities'.tr, _inputs, isDark),
            ],
            if (_showModalitySelectors) ...[
              const SizedBox(height: 10),
              _modalityRow(
                'importOutputModalities'.tr,
                _outputs,
                isDark,
                output: true,
              ),
              const SizedBox(height: 16),
              Text('importCapabilities'.tr, style: labelStyle),
              const SizedBox(height: 6),
              AppleCapabilitiesGroup(
                stream: _isRealtime || _stream,
                toolCall: _toolCall,
                reasoning: _reasoning,
                isDark: isDark,
                onStream: _isRealtime
                    ? null
                    : (v) => setState(() => _stream = v),
                onToolCall: (v) => setState(() => _toolCall = v),
                onReasoning: (v) => setState(() => _reasoning = v),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildFooter(bool isDark) {
    final accent = AppleDialogStyle.accent(isDark);
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 14),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: AppleDialogStyle.separator(isDark)),
        ),
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(18)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          AppleSecondaryButton(
            label: 'cancel'.tr,
            isDark: isDark,
            onPressed: () => Get.back(),
          ),
          const SizedBox(width: 10),
          AppleFilledButton(
            label: _isEditing ? 'save'.tr : 'add'.tr,
            color: accent,
            onPressed: _submit,
          ),
        ],
      ),
    );
  }
}
