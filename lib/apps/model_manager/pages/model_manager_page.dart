import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../controllers/model_manager_controller.dart';
import '../widgets/sidebar.dart';
import '../widgets/model_library_view.dart';
import '../widgets/local_models_view.dart';
import '../widgets/remote_models_view.dart';
import '../widgets/app_models_view.dart';
import '../widgets/settings_view.dart';
import '../widgets/api_docs_view.dart';
import '../widgets/model_group_widgets.dart' show modelManagerBackgroundColor;

/// Model management view
class ModelManagerPage extends StatefulWidget {
  const ModelManagerPage({super.key});

  @override
  State<ModelManagerPage> createState() => _ModelManagerPageState();
}

class _ModelManagerPageState extends State<ModelManagerPage> {
  final TextEditingController searchController = TextEditingController();
  final ScrollController scrollController = ScrollController();

  @override
  void dispose() {
    searchController.dispose();
    scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // The grouped model lists paint the same color behind their pinned headers, so it has a single source.
    final bgColor = modelManagerBackgroundColor(isDark);

    return Container(
      color: bgColor,
      child: Row(
        children: [
          const ModelManagerSidebar(),
          Expanded(
            child: Obx(() {
              final controller = Get.find<ModelManagerController>();
              
              // If an API document is being viewed, show the detail page
              if (controller.apiDocsModel.value != null) {
                return ApiDocsView(model: controller.apiDocsModel.value!);
              }
              
              switch (controller.currentTab.value) {
                case 0:
                  return ModelLibraryView(
                    searchController: searchController,
                  );
                case 1:
                  return const LocalModelsView();
                case 2:
                  return const RemoteModelsView();
                case 3:
                  return const AppModelsView();
                case 4:
                  return const SettingsView();
                default:
                  return ModelLibraryView(
                    searchController: searchController,
                  );
              }
            }),
          ),
        ],
      ),
    );
  }
}
