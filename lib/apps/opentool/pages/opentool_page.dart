import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

import '../controllers/opentool_controller.dart';
import '../widgets/app_open_tool_panel.dart';
import '../widgets/tool_list_view.dart';
import '../widgets/server_list_view.dart';
import '../widgets/settings_view.dart';
import '../widgets/hub_view.dart';
import '../widgets/skill_list_view.dart';
import '../widgets/mcp_list_view.dart';

class OpenToolPage extends StatelessWidget {
  const OpenToolPage({super.key});

  static List<_NavItem> get _navItems => [
    _NavItem(
      icon: Icons.widgets_outlined,
      activeIcon: Icons.widgets,
      label: 'opentoolTools'.tr,
      tabIndex: OpenToolTabIndex.tools,
    ),
    _NavItem(
      icon: Icons.dns_outlined,
      activeIcon: Icons.dns,
      label: 'opentoolServers'.tr,
      tabIndex: OpenToolTabIndex.servers,
    ),
    _NavItem(
      icon: Icons.hub_outlined,
      activeIcon: Icons.hub,
      label: 'opentoolHub'.tr,
      tabIndex: OpenToolTabIndex.hub,
    ),
    _NavItem(
      icon: Icons.menu_book_outlined,
      activeIcon: Icons.menu_book,
      label: 'opentoolSkills'.tr,
      tabIndex: OpenToolTabIndex.skills,
    ),
    _NavItem(
      icon: Icons.device_hub_outlined,
      activeIcon: Icons.device_hub,
      label: 'opentoolMcp'.tr,
      tabIndex: OpenToolTabIndex.mcp,
    ),
    _NavItem(
      icon: Icons.extension_outlined,
      activeIcon: Icons.extension,
      label: 'appToolsTitle'.tr,
      tabIndex: OpenToolTabIndex.appTools,
    ),
    _NavItem(
      icon: Icons.settings_outlined,
      activeIcon: Icons.settings,
      label: 'opentoolSettings'.tr,
      tabIndex: OpenToolTabIndex.settings,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final controller = Get.find<OpenToolController>();

    final sidebarBg = isDark
        ? const Color(0xFF1C2022)
        : const Color(0xFFF5F5F7);
    final contentBg = isDark
        ? const Color(0xFF22262A)
        : const Color(0xFFF5F5F7);
    final dividerColor = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : Colors.grey.shade200;

    return Row(
      children: [
        // Sidebar
        Container(
          width: 200,
          color: sidebarBg,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
                child: Row(
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: const Color(0xFF5856D6),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(
                        Icons.hub,
                        size: 18,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'OpenTool',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: isDark ? Colors.white : const Color(0xFF1D1D1F),
                      ),
                    ),
                  ],
                ),
              ),
              // Daemon status
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Obx(() {
                  final connected = controller.isDaemonConnected.value;
                  return Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: connected
                              ? const Color(0xFF34C759)
                              : Colors.grey.shade400,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        connected
                            ? 'daemonConnected'.tr
                            : 'daemonDisconnected'.tr,
                        style: TextStyle(
                          fontSize: 11,
                          color: isDark ? Colors.white38 : Colors.grey.shade500,
                        ),
                      ),
                    ],
                  );
                }),
              ),
              Divider(height: 1, color: dividerColor),
              const SizedBox(height: 8),
              // Nav items
              Expanded(
                child: Obx(() {
                  final currentTab = controller.selectedTabIndex.value;
                  final items = _navItems;
                  return ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final item = items[index];
                      return _buildNavTile(
                        item,
                        item.tabIndex == currentTab,
                        isDark,
                        () {
                          controller.selectedTabIndex.value = item.tabIndex;
                          if (item.tabIndex == OpenToolTabIndex.hub) {
                            controller.ensureHubLoaded();
                          }
                          if (item.tabIndex == OpenToolTabIndex.skills) {
                            controller.ensureSkillsLoaded();
                          }
                          if (item.tabIndex == OpenToolTabIndex.mcp) {
                            controller.ensureMcpsLoaded();
                          }
                        },
                      );
                    },
                  );
                }),
              ),
              Divider(height: 1, color: dividerColor),
              _OpenToolHubLink(isDark: isDark),
            ],
          ),
        ),
        // Content
        Expanded(
          child: Container(
            color: contentBg,
            child: Obx(() {
              final tabIndex = controller.selectedTabIndex.value;
              if (!controller.isDaemonConnected.value &&
                  (tabIndex == OpenToolTabIndex.tools ||
                      tabIndex == OpenToolTabIndex.servers)) {
                return _buildDisconnectedState(context, controller, isDark);
              }
              return Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    if (tabIndex != OpenToolTabIndex.appTools &&
                        controller.errorMessage.value.isNotEmpty) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.red.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.error_outline,
                              size: 18,
                              color: Colors.redAccent,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(controller.errorMessage.value),
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              onPressed: () =>
                                  controller.errorMessage.value = '',
                              icon: const Icon(Icons.close, size: 16),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    Expanded(child: _buildContent(tabIndex)),
                  ],
                ),
              );
            }),
          ),
        ),
      ],
    );
  }

  static Widget _buildNavTile(
    _NavItem item,
    bool isSelected,
    bool isDark,
    VoidCallback onTap,
  ) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        margin: const EdgeInsets.only(bottom: 4),
        decoration: BoxDecoration(
          color: isSelected
              ? const Color(0xFF5856D6).withValues(alpha: 0.12)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(
              isSelected ? item.activeIcon : item.icon,
              size: 18,
              color: isSelected
                  ? const Color(0xFF5856D6)
                  : (isDark ? Colors.white54 : Colors.grey.shade600),
            ),
            const SizedBox(width: 10),
            Text(
              item.label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                color: isSelected
                    ? const Color(0xFF5856D6)
                    : (isDark ? Colors.white : const Color(0xFF1D1D1F)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Widget _buildContent(int tabIndex) {
    switch (tabIndex) {
      case OpenToolTabIndex.tools:
        return const ToolListView();
      case OpenToolTabIndex.servers:
        return const ServerListView();
      case OpenToolTabIndex.hub:
        return const OpenToolHubView();
      case OpenToolTabIndex.skills:
        return const OpenToolSkillListView();
      case OpenToolTabIndex.mcp:
        return const OpenToolMcpListView();
      case OpenToolTabIndex.appTools:
        return const AppOpenToolPanel();
      case OpenToolTabIndex.settings:
        return const OpenToolSettingsView();
      default:
        return const ToolListView();
    }
  }

  static Widget _buildDisconnectedState(
    BuildContext context,
    OpenToolController controller,
    bool isDark,
  ) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.cloud_off_outlined,
            size: 56,
            color: isDark ? Colors.white24 : Colors.grey.shade300,
          ),
          const SizedBox(height: 20),
          Text(
            'daemonNotConnected'.tr,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white70 : const Color(0xFF1D1D1F),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'daemonNotConnectedHint'.tr,
            style: TextStyle(
              fontSize: 13,
              color: isDark ? Colors.white38 : Colors.grey.shade500,
            ),
          ),
          const SizedBox(height: 24),
          ElevatedButton.icon(
            onPressed: controller.restartDaemonAndReconnect,
            icon: const Icon(Icons.refresh, size: 18),
            label: Text('reconnect'.tr),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF5856D6),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            ),
          ),
        ],
      ),
    );
  }
}

class _NavItem {
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final int tabIndex;

  const _NavItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.tabIndex,
  });
}

class _OpenToolHubLink extends StatefulWidget {
  final bool isDark;
  const _OpenToolHubLink({required this.isDark});

  @override
  State<_OpenToolHubLink> createState() => _OpenToolHubLinkState();
}

class _OpenToolHubLinkState extends State<_OpenToolHubLink> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    const brandColor = Color(0xFF5856D6);
    final labelColor = widget.isDark ? Colors.white38 : Colors.grey.shade500;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () {
          launchUrl(
            Uri.parse('https://www.opentool-hub.com/'),
            mode: LaunchMode.externalApplication,
          );
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          margin: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: _hovering
                ? brandColor.withValues(alpha: 0.10)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(
                Icons.language,
                size: 14,
                color: _hovering ? brandColor : labelColor,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'OpenTool Hub',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: _hovering ? brandColor : labelColor,
                  ),
                ),
              ),
              Icon(
                Icons.open_in_new,
                size: 11,
                color: _hovering
                    ? brandColor
                    : labelColor.withValues(alpha: 0.6),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
