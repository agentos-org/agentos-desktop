import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;
import 'package:agentos_runtime/agentos_runtime.dart' hide RuntimeTrString;

import '../../../services/system/notification_service.dart';
import 'apple_dialog_widgets.dart';

/// Full configuration filled in by the user in the "Import local model" dialog
class ImportModelConfig {
  /// Model name filled in by the user (usable as the modelId; derived from the source file name when empty)
  final String? name;

  /// Alias filled in by the user (written to the metadata as both displayName / alias; falls back to modelId when empty)
  final String? alias;

  /// Description filled in by the user (written to both description / descriptionZh)
  final String? description;

  final ModelTask task;

  /// Model provider chosen by the user, restricted to values in [ModelProvider.all].
  final String provider;
  final List<Modality> inputModalities;
  final List<Modality> outputModalities;
  final ModelCapabilities capabilities;
  final String mainModelPath;
  final String? mmprojPath;
  final String? vocoderPath;

  const ImportModelConfig({
    this.name,
    this.alias,
    this.description,
    required this.task,
    this.provider = ModelProvider.openaiCompatible,
    required this.inputModalities,
    required this.outputModalities,
    required this.capabilities,
    required this.mainModelPath,
    this.mmprojPath,
    this.vocoderPath,
  });
}

/// One-page import dialog (Apple style)
///
/// Replaces the old multi-step flow "task selection -> embedding subtype -> mmproj note -> two file pickers".
/// Input/output modality options are exposed only when task=chat; other tasks keep the defaults inside [_applyTaskDefaults]
/// (embedding=[text]/empty, asr=[audio]/[text], tts=[text]/[audio]).
class ImportModelConfigDialog extends StatefulWidget {
  const ImportModelConfigDialog({super.key});

  /// Show the dialog and wait for the user's input. Returns null when cancelled.
  static Future<ImportModelConfig?> show() {
    return Get.dialog<ImportModelConfig>(
      const ImportModelConfigDialog(),
      barrierDismissible: false,
    );
  }

  @override
  State<ImportModelConfigDialog> createState() => _ImportModelConfigDialogState();
}

class _ImportModelConfigDialogState extends State<ImportModelConfigDialog> {
  final _nameCtrl = TextEditingController();
  final _aliasCtrl = TextEditingController();
  final _descriptionCtrl = TextEditingController();

  ModelTask _task = ModelTask.chat;
  String _provider = ModelProvider.openaiCompatible;
  late Set<Modality> _inputs;
  late Set<Modality> _outputs;
  bool _stream = true;
  bool _toolCall = true;
  bool _reasoning = true;

  String? _mainPath;
  String? _mmprojPath;
  String? _vocoderPath;

  @override
  void initState() {
    super.initState();
    _applyTaskDefaults(_task);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _aliasCtrl.dispose();
    _descriptionCtrl.dispose();
    super.dispose();
  }

  /// Reset sensible defaults for the input/output modalities and capabilities according to task
  void _applyTaskDefaults(ModelTask task) {
    switch (task) {
      case ModelTask.image:
      case ModelTask.video:
      case ModelTask.music:
      case ModelTask.realtime:
        throw UnsupportedError('${task.name} is not a local model task');
      case ModelTask.chat:
        _inputs = {Modality.text};
        _outputs = {Modality.text};
        _stream = true;
        _toolCall = true;
        _reasoning = true;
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
    }
  }

  bool get _needsMmproj =>
      // A decision model may optionally come with an mmproj (such as the multimodal decision model Clef)
      _task == ModelTask.decision ||
      ((_task == ModelTask.chat || _task == ModelTask.embedding) &&
          (_inputs.contains(Modality.image) || _inputs.contains(Modality.video)));

  bool get _needsVocoder => _task == ModelTask.tts;

  bool get _showModalitySelectors => _task == ModelTask.chat;

  Future<void> _pickFile({
    required String dialogTitle,
    required void Function(String path) onPicked,
  }) async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['gguf', 'bin'],
      dialogTitle: dialogTitle,
    );
    if (result == null || result.files.isEmpty) return;
    final picked = result.files.first.path;
    if (picked == null) {
      NotificationService.instance.error('error'.tr, 'cannotGetFilePath'.tr);
      return;
    }
    setState(() => onPicked(picked));
  }

  void _submit() {
    if (_mainPath == null || _mainPath!.isEmpty) {
      NotificationService.instance.warning(
        'warning'.tr,
        'importValidationMainMissing'.tr,
      );
      return;
    }
    if (_inputs.isEmpty) {
      NotificationService.instance.warning(
        'warning'.tr,
        'importValidationInputModalitiesEmpty'.tr,
      );
      return;
    }

    final nameText = _nameCtrl.text.trim();
    final aliasText = _aliasCtrl.text.trim();
    final descriptionText = _descriptionCtrl.text.trim();

    // A decision model that has an mmproj chosen is treated as supporting image input
    final effectiveInputs = <Modality>{
      ..._inputs,
      if (_task == ModelTask.decision &&
          _mmprojPath != null &&
          _mmprojPath!.isNotEmpty)
        Modality.image,
    };

    Get.back<ImportModelConfig>(
      result: ImportModelConfig(
        name: nameText.isEmpty ? null : nameText,
        alias: aliasText.isEmpty ? null : aliasText,
        description: descriptionText.isEmpty ? null : descriptionText,
        task: _task,
        provider: _provider,
        inputModalities: effectiveInputs.toList()..sort((a, b) => a.index.compareTo(b.index)),
        outputModalities: _outputs.toList()..sort((a, b) => a.index.compareTo(b.index)),
        capabilities: ModelCapabilities(
          stream: _stream,
          toolCall: _toolCall,
          reasoning: _reasoning,
        ),
        mainModelPath: _mainPath!,
        mmprojPath: _needsMmproj ? _mmprojPath : null,
        vocoderPath: _needsVocoder ? _vocoderPath : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // Height strategy: base 860 (including the three inputs name/alias/description), and +64 more when there is an mmproj
    final baseMaxHeight = 930.0;
    final extraForMmproj = _needsMmproj ? 64.0 : 0.0;
    final desiredMaxHeight = baseMaxHeight + extraForMmproj;

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 32),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxH = constraints.maxHeight.isFinite
              ? (desiredMaxHeight < constraints.maxHeight
                  ? desiredMaxHeight
                  : constraints.maxHeight)
              : desiredMaxHeight;
          return ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 520, maxHeight: maxH),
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
          Flexible(child: _buildBody(isDark)),
          _buildFooter(isDark),
        ],
      ),
    );
  }

  Widget _buildHeader(bool isDark) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 22, 24, 16),
      child: Text(
        'importModelConfigTitle'.tr,
        style: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.3,
          color: AppleDialogStyle.labelColor(isDark),
        ),
      ),
    );
  }

  Widget _buildBody(bool isDark) {
    final accent = AppleDialogStyle.accent(isDark);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppleTextFormField(
            controller: _nameCtrl,
            label: 'importName'.tr,
            hint: 'importNameHint'.tr,
            isDark: isDark,
          ),
          const SizedBox(height: 12),
          AppleTextFormField(
            controller: _aliasCtrl,
            label: 'aliasLabel'.tr,
            hint: 'aliasHint'.tr,
            isDark: isDark,
          ),
          const SizedBox(height: 12),
          AppleTextFormField(
            controller: _descriptionCtrl,
            label: 'descriptionLabel'.tr,
            hint: 'descriptionHint'.tr,
            isDark: isDark,
          ),
          const SizedBox(height: 20),
          AppleSectionLabel(text: 'importTask'.tr, isDark: isDark),
          const SizedBox(height: 10),
          AppleTaskSelector(
            selected: _task,
            isDark: isDark,
            onSelected: (t) {
              setState(() {
                _task = t;
                _applyTaskDefaults(t);
                _mmprojPath = null;
                _vocoderPath = null;
              });
            },
          ),
          const SizedBox(height: 20),
          AppleSectionLabel(text: 'modelProviderLabel'.tr, isDark: isDark),
          const SizedBox(height: 10),
          AppleProviderSelector(
            selected: _provider,
            isDark: isDark,
            accentColor: accent,
            onSelected: (p) => setState(() => _provider = p),
          ),
          if (_showModalitySelectors) ...[
            const SizedBox(height: 20),
            AppleSectionLabel(text: 'importInputModalities'.tr, isDark: isDark),
            const SizedBox(height: 10),
            AppleModalitySelector(
              selected: _inputs,
              isDark: isDark,
              accentColor: accent,
              onToggle: (m) => setState(() {
                _inputs.contains(m) ? _inputs.remove(m) : _inputs.add(m);
              }),
            ),
            const SizedBox(height: 20),
            AppleSectionLabel(text: 'importOutputModalities'.tr, isDark: isDark),
            const SizedBox(height: 10),
            AppleModalitySelector(
              selected: _outputs,
              isDark: isDark,
              accentColor: accent,
              onToggle: (m) => setState(() {
                _outputs.contains(m) ? _outputs.remove(m) : _outputs.add(m);
              }),
            ),
            const SizedBox(height: 20),
            AppleSectionLabel(text: 'importCapabilities'.tr, isDark: isDark),
            const SizedBox(height: 6),
            AppleCapabilitiesGroup(
              stream: _stream,
              toolCall: _toolCall,
              reasoning: _reasoning,
              isDark: isDark,
              onStream: (v) => setState(() => _stream = v),
              onToolCall: (v) => setState(() => _toolCall = v),
              onReasoning: (v) => setState(() => _reasoning = v),
            ),
          ],
          const SizedBox(height: 22),
          _buildFilePicker(
            isDark: isDark,
            label: 'importMainModelFile'.tr,
            required: true,
            path: _mainPath,
            onPick: () => _pickFile(
              dialogTitle: 'importMainModelFile'.tr,
              onPicked: (path) => _mainPath = path,
            ),
            onClear: _mainPath == null
                ? null
                : () => setState(() => _mainPath = null),
          ),
          if (_needsMmproj) ...[
            const SizedBox(height: 10),
            _buildFilePicker(
              isDark: isDark,
              label: 'importMmprojFile'.tr,
              required: false,
              path: _mmprojPath,
              onPick: () => _pickFile(
                dialogTitle: 'importMmprojFile'.tr,
                onPicked: (path) => _mmprojPath = path,
              ),
              onClear: _mmprojPath == null
                  ? null
                  : () => setState(() => _mmprojPath = null),
            ),
          ],
          if (_needsVocoder) ...[
            const SizedBox(height: 10),
            _buildFilePicker(
              isDark: isDark,
              label: 'importVocoderFile'.tr,
              required: false,
              path: _vocoderPath,
              onPick: () => _pickFile(
                dialogTitle: 'importVocoderFile'.tr,
                onPicked: (path) => _vocoderPath = path,
              ),
              onClear: _vocoderPath == null
                  ? null
                  : () => setState(() => _vocoderPath = null),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFooter(bool isDark) {
    final accent = AppleDialogStyle.accent(isDark);
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: AppleDialogStyle.separator(isDark))),
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(18)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          AppleSecondaryButton(
            label: 'cancel'.tr,
            isDark: isDark,
            onPressed: () => Get.back<ImportModelConfig>(result: null),
          ),
          const SizedBox(width: 10),
          AppleFilledButton(
            label: 'importStartButton'.tr,
            icon: CupertinoIcons.arrow_down_doc,
            color: accent,
            onPressed: _submit,
          ),
        ],
      ),
    );
  }

  Widget _buildFilePicker({
    required bool isDark,
    required String label,
    required bool required,
    required String? path,
    required VoidCallback onPick,
    VoidCallback? onClear,
  }) {
    final hasFile = path != null && path.isNotEmpty;
    final accent = AppleDialogStyle.accent(isDark);
    final borderColor = hasFile
        ? accent.withValues(alpha: 0.5)
        : AppleDialogStyle.separator(isDark);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: BoxDecoration(
        color: AppleDialogStyle.secondaryBg(isDark),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor, width: hasFile ? 1.2 : 0.5),
      ),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: hasFile
                  ? accent.withValues(alpha: 0.15)
                  : AppleDialogStyle.tertiaryBg(isDark),
              borderRadius: BorderRadius.circular(8),
            ),
            alignment: Alignment.center,
            child: Icon(
              hasFile
                  ? CupertinoIcons.checkmark_alt
                  : CupertinoIcons.arrow_up_doc,
              size: 16,
              color: hasFile ? accent : AppleDialogStyle.secondaryLabel(isDark),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: AppleDialogStyle.labelColor(isDark),
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(
                        color: required
                            ? const Color(0xFFFF3B30).withValues(alpha: isDark ? 0.25 : 0.12)
                            : AppleDialogStyle.tertiaryBg(isDark),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        required
                            ? 'importFileRequired'.tr
                            : 'importFileOptional'.tr,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w500,
                          color: required
                              ? const Color(0xFFFF3B30)
                              : AppleDialogStyle.tertiaryLabel(isDark),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  hasFile ? p.basename(path) : 'importChooseFile'.tr,
                  style: TextStyle(
                    fontSize: 12,
                    color: hasFile
                        ? AppleDialogStyle.secondaryLabel(isDark)
                        : AppleDialogStyle.tertiaryLabel(isDark),
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          if (hasFile && onClear != null)
            AppleIconButton(
              icon: CupertinoIcons.xmark,
              color: AppleDialogStyle.tertiaryLabel(isDark),
              tooltip: 'clear'.tr,
              onPressed: onClear,
            ),
          AppleTextButton(
            label: hasFile ? 'importChangeFile'.tr : 'importChooseFile'.tr,
            color: accent,
            onPressed: onPick,
          ),
        ],
      ),
    );
  }
}
