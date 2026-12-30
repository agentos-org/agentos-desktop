import 'package:get/get.dart';

/// After the theme / locale controllers finish registering asynchronously, notify the root component to rebuild,
/// so as to switch from the Splash-only [GetMaterialApp] to the full app shell with [themeMode].
class AppRootRebuild extends GetxController {
  void notifyShell() => update();
}
