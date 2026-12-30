import 'package:flutter/material.dart';
import 'package:get/get.dart';

import 'nearby_transfer_controller.dart';
import 'widgets/nearby_sidebar.dart';
import 'pages/nearby_send_page.dart';
import 'pages/nearby_receive_page.dart';
import 'pages/nearby_settings_page.dart';

/// Standalone nearby transfer app
/// Uses a sidebar navigation + right content area layout, consistent with Settings / Model Manager
class NearbyTransferApp extends StatefulWidget {
  const NearbyTransferApp({super.key});

  @override
  State<NearbyTransferApp> createState() => _NearbyTransferAppState();
}

class _NearbyTransferAppState extends State<NearbyTransferApp> {
  @override
  void initState() {
    super.initState();
    Get.put(NearbyTransferController());
  }

  @override
  void dispose() {
    Get.delete<NearbyTransferController>();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final contentBg = isDark ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F7);

    return Scaffold(
      backgroundColor: contentBg,
      body: Row(
        children: [
          const NearbySidebar(),
          VerticalDivider(
            width: 1,
            thickness: 1,
            color: isDark ? Colors.white12 : Colors.grey.shade200,
          ),
          Expanded(
            child: _buildContentArea(),
          ),
        ],
      ),
    );
  }

  Widget _buildContentArea() {
    final controller = Get.find<NearbyTransferController>();
    return Obx(() {
      switch (controller.currentNavIndex.value) {
        case 0:
          return const NearbySendPage();
        case 1:
          return const NearbyReceivePage();
        case 2:
          return const NearbySettingsPage();
        default:
          return const NearbySendPage();
      }
    });
  }
}
