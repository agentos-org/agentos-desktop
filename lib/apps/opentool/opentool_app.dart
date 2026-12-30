import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'controllers/opentool_controller.dart';
import 'pages/opentool_page.dart';

class OpenToolApp extends StatefulWidget {
  const OpenToolApp({super.key});

  @override
  State<OpenToolApp> createState() => _OpenToolAppState();
}

class _OpenToolAppState extends State<OpenToolApp> {
  @override
  void initState() {
    super.initState();
    if (!Get.isRegistered<OpenToolController>()) {
      Get.put(OpenToolController());
    }
  }

  @override
  void dispose() {
    if (Get.isRegistered<OpenToolController>()) {
      Get.delete<OpenToolController>();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return const OpenToolPage();
  }
}
