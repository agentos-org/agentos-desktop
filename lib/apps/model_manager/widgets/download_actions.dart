import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../controllers/model_manager_controller.dart';
import '../models/model_info.dart';

/// Download action button area in the model library
class DownloadActions extends StatelessWidget {
  final ModelInfo model;
  final String? downloadStatusText;
  
  const DownloadActions({
    super.key,
    required this.model,
    this.downloadStatusText,
  });

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<ModelManagerController>();
    
    // Download completed
    if (model.isDownloaded) {
      return Row(
        children: [
          TextButton.icon(
            onPressed: () => controller.navigateToLocalModel(model.id),
            label: Text('viewModel'.tr),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF667eea),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline, size: 20),
            color: Colors.grey.shade400,
            onPressed: () => controller.deleteModel(model.id),
            tooltip: 'deleteModel'.tr,
          ),
        ],
      );
    }
    
    // Downloading
    if (model.isDownloading) {
      return SizedBox(
        width: 180,
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: model.downloadProgress,
                      backgroundColor: Colors.grey.shade200,
                      valueColor: const AlwaysStoppedAnimation(Color(0xFF667eea)),
                      minHeight: 6,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    downloadStatusText ?? '${(model.downloadProgress * 100).toStringAsFixed(0)}%',
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.grey.shade600,
                      fontWeight: FontWeight.w500,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Pause button
                    InkWell(
                      onTap: () => controller.pauseDownload(model.id),
                      borderRadius: BorderRadius.circular(4),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(Icons.pause_rounded, size: 18, color: Colors.orange.shade600),
                      ),
                    ),
                    const SizedBox(width: 4),
                    // Cancel button
                    InkWell(
                      onTap: () => controller.cancelDownload(model.id),
                      borderRadius: BorderRadius.circular(4),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(Icons.close_rounded, size: 18, color: Colors.red.shade400),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      );
    }
    
    // Paused
    if (model.isPaused) {
      return SizedBox(
        width: 180,
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: model.downloadProgress,
                      backgroundColor: Colors.grey.shade200,
                      valueColor: AlwaysStoppedAnimation(Colors.orange.shade400),
                      minHeight: 6,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.pause_circle_outline, size: 14, color: Colors.orange.shade600),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          '${'paused'.tr} ${(model.downloadProgress * 100).toStringAsFixed(0)}%',
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.orange.shade600,
                            fontWeight: FontWeight.w500,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Resume button
                    InkWell(
                      onTap: () => controller.resumeDownload(model.id),
                      borderRadius: BorderRadius.circular(4),
                      child: const Padding(
                        padding: EdgeInsets.all(4),
                        child: Icon(Icons.play_arrow_rounded, size: 18, color: Color(0xFF34C759)),
                      ),
                    ),
                    const SizedBox(width: 4),
                    // Cancel button
                    InkWell(
                      onTap: () => controller.cancelDownload(model.id),
                      borderRadius: BorderRadius.circular(4),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(Icons.close_rounded, size: 18, color: Colors.red.shade400),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      );
    }
    
    // Not downloaded / idle state
    return ElevatedButton.icon(
      onPressed: () => controller.downloadModel(model.id),
      icon: const Icon(Icons.download_rounded, size: 18),
      label: Text(model.size),
      style: ElevatedButton.styleFrom(
        backgroundColor: const Color(0xFF667eea),
        foregroundColor: Colors.white,
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
      ),
    );
  }
}
