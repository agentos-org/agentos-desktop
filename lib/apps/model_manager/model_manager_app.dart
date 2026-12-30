import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'controllers/model_manager_controller.dart';
import 'pages/model_manager_page.dart';

// Re-export the types for external use
export 'controllers/model_manager_controller.dart';
export 'models/model_info.dart';

/// Model management app
/// Local large model management tool, supporting llama.cpp server
class ModelManagerApp extends StatelessWidget {
  const ModelManagerApp({super.key});

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<ModelManagerController>()) {
      Get.put(ModelManagerController(), permanent: true);
    }
    
    return GetBuilder<ModelManagerController>(
      builder: (controller) {
        return const ModelManagerPage();
      },
    );
  }
}
