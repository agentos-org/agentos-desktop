import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:agentos_runtime/agentos_runtime.dart' hide RuntimeTrString;
import '../controllers/model_manager_controller.dart';
import '../models/model_info.dart';
import 'model_task_chip.dart';
import 'dialogs.dart';
import 'import_model_dialog.dart';

/// Local models page
class LocalModelsView extends StatefulWidget {
  const LocalModelsView({super.key});

  @override
  State<LocalModelsView> createState() => _LocalModelsViewState();
}

class _LocalModelsViewState extends State<LocalModelsView> {
  final Map<String, GlobalKey> _modelKeys = {};
  Worker? _scrollWorker;

  @override
  void initState() {
    super.initState();
    final controller = Get.find<ModelManagerController>();
    _scrollWorker = ever(controller.targetModelId, (String? modelId) {
      if (modelId != null && modelId.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _scrollToModel(modelId);
          controller.targetModelId.value = null;
        });
      }
    });
  }

  @override
  void dispose() {
    _scrollWorker?.dispose();
    super.dispose();
  }

  void _scrollToModel(String modelId) {
    final key = _modelKeys[modelId];
    if (key?.currentContext != null) {
      Scrollable.ensureVisible(
        key!.currentContext!,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeInOut,
        alignment: 0.3,
      );
    }
  }

  GlobalKey _getKeyForModel(String modelId) {
    return _modelKeys.putIfAbsent(modelId, () => GlobalKey());
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final subtitleColor = isDark ? Colors.white70 : Colors.grey.shade600;
    final emptyIconColor = isDark ? Colors.white38 : Colors.grey.shade300;
    final emptyTextColor = isDark ? Colors.white70 : Colors.grey.shade600;
    final emptyHintColor = isDark ? Colors.white54 : Colors.grey.shade500;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(24),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'localModels'.tr,
                      style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold, color: titleColor),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'localModelsDesc'.tr,
                      style: TextStyle(fontSize: 14, color: subtitleColor),
                    ),
                  ],
                ),
              ),
              const _ImportButton(),
            ],
          ),
        ),
        Expanded(
          child: Obx(() {
            final controller = Get.find<ModelManagerController>();
            final localModels = controller.allBuiltinModels.where((m) =>
              m.isDownloaded || m.isDownloading || m.isPaused
            ).toList();

            if (localModels.isEmpty) {
              return Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.folder_open_rounded, size: 72, color: emptyIconColor),
                    const SizedBox(height: 20),
                    Text(
                      'noLocalModels'.tr,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w500,
                        color: emptyTextColor,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'goToModelLibrary'.tr,
                      style: TextStyle(fontSize: 14, color: emptyHintColor),
                    ),
                    const SizedBox(height: 20),
                    ElevatedButton.icon(
                      onPressed: () => controller.currentTab.value = 0,
                      icon: const Icon(Icons.explore),
                      label: Text('browseModelLibrary'.tr),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF667eea),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                      ),
                    ),
                  ],
                ),
              );
            }

            // Group by ModelTask
            final groupedModels = <ModelTask, List<ModelInfo>>{};
            for (final model in localModels) {
              groupedModels.putIfAbsent(model.type, () => []).add(model);
            }
            
            // Arrange the tasks in a predefined order (chat includes VLM, distinguished by capabilities.vision)
            const typeOrder = [
              ModelTask.chat,
              ModelTask.embedding,
              ModelTask.tts,
              ModelTask.asr,
              ModelTask.decision,
            ];
            
            final sortedTypes = typeOrder.where((t) => groupedModels.containsKey(t)).toList();

            return ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              itemCount: sortedTypes.length,
              itemBuilder: (context, index) {
                final type = sortedTypes[index];
                final models = groupedModels[type]!;
                return _ModelTypeSection(
                  type: type,
                  models: models,
                  getKeyForModel: _getKeyForModel,
                );
              },
            );
          }),
        ),
      ],
    );
  }
}

/// Model type group section
class _ModelTypeSection extends StatelessWidget {
  final ModelTask type;
  final List<ModelInfo> models;
  final GlobalKey Function(String modelId) getKeyForModel;
  
  const _ModelTypeSection({
    required this.type,
    required this.models,
    required this.getKeyForModel,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 12),
          child: ModelTaskChip(task: type),
        ),
        ...models.map((model) => _LocalModelCard(
          key: getKeyForModel(model.id),
          model: model,
        )),
        const SizedBox(height: 8),
      ],
    );
  }
}

/// Parse the downloadStatus value, handling the special key whose translation is deferred
String _resolveDownloadStatus(String? status) {
  if (status == null) return 'preparing'.tr;
  if (status == ModelManagerController.kDownloadInterruptedKey) {
    return 'downloadInterrupted'.tr;
  }
  return status;
}

/// Local model card
class _LocalModelCard extends StatelessWidget {
  final ModelInfo model;
  
  const _LocalModelCard({super.key, required this.model});

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<ModelManagerController>();
    final isDownloading = model.isDownloading || model.isPaused;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cardColor = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final titleColor = theme.textTheme.titleMedium?.color;
    final subtitleColor = isDark ? Colors.white70 : Colors.grey.shade600;
    final progressBgColor = isDark ? Colors.white24 : Colors.grey.shade200;
    final statusTextColor = isDark ? Colors.white54 : Colors.grey.shade500;

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: model.isRunning 
              ? const Color(0xFF34C759) 
              : isDownloading 
                  ? Colors.blue.shade300
                  : Colors.transparent,
          width: 2,
        ),
        boxShadow: [
          BoxShadow(
            color: model.isRunning
                ? const Color(0xFF34C759).withValues(alpha: 0.15)
                : isDownloading
                    ? Colors.blue.withValues(alpha: 0.1)
                    : isDark
                        ? Colors.black.withValues(alpha: 0.3)
                        : Colors.black.withValues(alpha: 0.04),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Colors.primaries[model.id.hashCode % Colors.primaries.length].shade400,
                      Colors.primaries[(model.id.hashCode + 5) % Colors.primaries.length].shade600,
                    ],
                  ),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(Icons.smart_toy_rounded, color: Colors.white, size: 32),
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
                        Text(
                          model.displayName,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                            color: titleColor,
                          ),
                        ),
                        if (model.showsInputModalities)
                          ...model.inputModalities.map(
                            (m) => ModalityChip(modality: m),
                          ),
                        if (model.isRunning)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: const Color(0xFF34C759),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'running'.tr,
                              style: const TextStyle(
                                fontSize: 11,
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        if (isDownloading)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: model.isPaused
                                  ? Colors.orange
                                  : Colors.blue,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              model.isPaused
                                  ? 'paused'.tr
                                  : 'downloading'.tr,
                              style: const TextStyle(
                                fontSize: 11,
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${model.parameters} · ${model.quantization} · ${model.actualSizeBytes != null ? ModelRepository.instance.formatFileSize(model.actualSizeBytes!) : model.size}',
                      style: TextStyle(
                        fontSize: 13,
                        color: subtitleColor,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              // Action button
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isDownloading) ...[
                    // Action button while downloading
                    if (model.canPause) ...[
                      IconButton(
                        onPressed: () => controller.pauseDownload(model.id),
                        icon: const Icon(Icons.pause_rounded),
                        color: Colors.orange,
                        tooltip: 'pauseDownload'.tr,
                        style: IconButton.styleFrom(
                          backgroundColor: isDark ? Colors.orange.withValues(alpha: 0.2) : Colors.orange.shade50,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ],
                    if (model.canResume) ...[
                      IconButton(
                        onPressed: () => controller.resumeDownload(model.id),
                        icon: const Icon(Icons.play_arrow_rounded),
                        color: Colors.blue,
                        tooltip: 'resumeDownload'.tr,
                        style: IconButton.styleFrom(
                          backgroundColor: isDark ? Colors.blue.withValues(alpha: 0.2) : Colors.blue.shade50,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 8),
                    IconButton(
                      onPressed: () => controller.cancelDownload(model.id),
                      icon: const Icon(Icons.close_rounded),
                      color: Colors.red,
                        tooltip: 'cancelDownload'.tr,
                      style: IconButton.styleFrom(
                        backgroundColor: isDark ? Colors.red.withValues(alpha: 0.2) : Colors.red.shade50,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ] else if (model.isStarting) ...[
                    // Starting button (disabled)
                    ElevatedButton.icon(
                      onPressed: null,
                      icon: const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                        ),
                      ),
                      label: Text('starting'.tr),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.orange.shade300,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: Colors.orange.shade300,
                        disabledForegroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _CtxSizeButton(model: model),
                    const SizedBox(width: 8),
                    _ApiDocsButton(model: model),
                    const SizedBox(width: 8),
                    _DeleteButton(model: model),
                  ] else if (model.isRunning) ...[
                    // Stop button
                    ElevatedButton.icon(
                      onPressed: () => controller.stopModel(model.id),
                      icon: const Icon(Icons.stop_rounded, size: 20),
                      label: Text('stop'.tr),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.orange,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _CtxSizeButton(model: model),
                    const SizedBox(width: 8),
                    _ApiDocsButton(model: model),
                    const SizedBox(width: 8),
                    _DeleteButton(model: model),
                  ] else ...[
                    // Start button
                    ElevatedButton.icon(
                      onPressed: () => controller.startModel(model.id),
                      icon: const Icon(Icons.play_arrow_rounded, size: 20),
                      label: Text('start'.tr),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF34C759),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _CtxSizeButton(model: model),
                    const SizedBox(width: 8),
                    _ApiDocsButton(model: model),
                    const SizedBox(width: 8),
                    _DeleteButton(model: model),
                  ],
                ],
              ),
            ],
          ),
          // Download progress bar
          if (isDownloading) ...[
            const SizedBox(height: 16),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                        child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: model.downloadProgress,
                          minHeight: 6,
                          backgroundColor: progressBgColor,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            model.isPaused ? Colors.orange : Colors.blue,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      '${(model.downloadProgress * 100).toStringAsFixed(1)}%',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: model.isPaused ? Colors.orange : Colors.blue,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  _resolveDownloadStatus(controller.downloadStatus[model.id]),
                  style: TextStyle(
                    fontSize: 12,
                    color: statusTextColor,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// ctx-size settings button
class _CtxSizeButton extends StatelessWidget {
  final ModelInfo model;
  
  const _CtxSizeButton({required this.model});

  bool _supportsCtxSize(ModelTask type) {
    // The -b/-ub of decision models are set automatically from the context length, and adjusting is allowed as well
    return type == ModelTask.chat ||
        type == ModelTask.embedding ||
        type == ModelTask.decision;
  }

  @override
  Widget build(BuildContext context) {
    if (!_supportsCtxSize(model.type)) return const SizedBox.shrink();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: isDark ? Colors.orange.withValues(alpha: 0.25) : Colors.orange.withValues(alpha: 0.15),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: () => ModelManagerDialogs.showCtxSizeDialog(model),
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          child: Icon(Icons.tune_rounded, size: 20, color: isDark ? Colors.orange.shade300 : Colors.orange.shade700),
        ),
      ),
    );
  }
}

/// API documentation entry button
class _ApiDocsButton extends StatelessWidget {
  final ModelInfo model;
  
  const _ApiDocsButton({required this.model});

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<ModelManagerController>();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF667eea).withValues(alpha: 0.2) : const Color(0xFF667eea).withValues(alpha: 0.1);
    final textColor = isDark ? const Color(0xFF8E8EFF) : const Color(0xFF667eea);
    return Material(
      color: bgColor,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: () => controller.openApiDocs(model),
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          child: Text(
            'API',
            style: TextStyle(
              color: textColor,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

/// Delete button
class _DeleteButton extends StatelessWidget {
  final ModelInfo model;
  
  const _DeleteButton({required this.model});

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<ModelManagerController>();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return IconButton(
      onPressed: () => ModelManagerDialogs.showDeleteConfirmDialog(controller, model),
      icon: const Icon(Icons.delete_outline_rounded),
      color: isDark ? Colors.white54 : Colors.grey.shade400,
      style: IconButton.styleFrom(
        backgroundColor: isDark ? Colors.white12 : Colors.grey.shade100,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
      ),
    );
  }
}

/// Import button
class _ImportButton extends StatelessWidget {
  const _ImportButton();

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<ModelManagerController>();
    
    return Obx(() {
      final isImporting = controller.isImporting.value;
      final progress = controller.importProgress.value;
      
      if (isImporting) {
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFF667eea).withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: const Color(0xFF667eea).withValues(alpha: 0.3),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  value: progress > 0 ? progress : null,
                  strokeWidth: 2,
                  color: const Color(0xFF667eea),
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  controller.importStatus.value.isNotEmpty
                      ? '${controller.importStatus.value} ${(progress * 100).toStringAsFixed(0)}%'
                      : (progress > 0 
                          ? '${'importing'.tr} ${(progress * 100).toStringAsFixed(0)}%'
                          : 'importing'.tr),
                  style: const TextStyle(
                    fontSize: 14,
                    color: Color(0xFF667eea),
                    fontWeight: FontWeight.w500,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        );
      }
      
      final isDark = Theme.of(context).brightness == Brightness.dark;
      final color = isDark ? Colors.white : const Color(0xFF1D1D1F);
      return TextButton.icon(
        onPressed: () => _handleImportModel(controller),
        icon: Icon(Icons.file_download_rounded, size: 18, color: color),
        label: Text(
          'importModel'.tr,
          style: TextStyle(color: color, fontWeight: FontWeight.w500),
        ),
      );
    });
  }

  /// Handle model import
  ///
  /// Pop up the one-page [ImportModelConfigDialog], letting the user configure all the fields needed by the local model structure at once;
  /// after submission it is handed to [ModelManagerController.importModel] to complete the file
  /// copy and metadata persistence.
  Future<void> _handleImportModel(ModelManagerController controller) async {
    final config = await ImportModelConfigDialog.show();
    if (config == null) return;

    await controller.importModel(
      modelPath: config.mainModelPath,
      task: config.task,
      name: config.name,
      // The alias is written as both displayName / alias (keeping the two fields consistent)
      displayName: config.alias,
      alias: config.alias,
      description: config.description,
      provider: config.provider,
      inputModalities: config.inputModalities,
      outputModalities: config.outputModalities,
      capabilities: config.capabilities,
      mmprojPath: config.mmprojPath,
      vocoderPath: config.vocoderPath,
    );
  }
}
