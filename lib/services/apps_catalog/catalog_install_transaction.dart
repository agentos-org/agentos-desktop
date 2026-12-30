import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

/// Catalog store directory overwrite install transaction (agentos-desktop local data only).
enum CatalogInstallTransactionPhase {
  preparing,
  ready,
  committing,
  done,
}

enum CatalogInstallParentKind {
  installedApps,
  bundledApps,
}

class CatalogInstallTransaction {
  CatalogInstallTransaction({
    required this.localInstallId,
    required this.catalogAppId,
    required this.parentKind,
    required this.installParentDir,
    required this.phase,
    required this.stagingRoot,
    required this.liveRoot,
    required this.backupRoot,
    this.previousAppInfoJson,
    this.expectedInstalledRelative,
  });

  final String localInstallId;
  final String catalogAppId;
  final CatalogInstallParentKind parentKind;
  final String installParentDir;
  final CatalogInstallTransactionPhase phase;
  final String stagingRoot;
  final String liveRoot;
  final String backupRoot;
  final Map<String, dynamic>? previousAppInfoJson;
  final String? expectedInstalledRelative;

  static String transactionsRoot(String dataDir) =>
      path.join(dataDir, 'catalog_install_transactions');

  static String stagingDirFor(String installParentDir, String localInstallId) =>
      path.join(installParentDir, '$localInstallId.catalog_staging');

  static String backupDirFor(String installParentDir, String localInstallId) =>
      path.join(installParentDir, '$localInstallId.catalog_prev');

  static String liveDirFor(String installParentDir, String localInstallId) =>
      path.join(installParentDir, localInstallId);

  static String transactionFilePath(String dataDir, String localInstallId) =>
      path.join(transactionsRoot(dataDir), '$localInstallId.json');

  Map<String, dynamic> toJson() => {
        'localInstallId': localInstallId,
        'catalogAppId': catalogAppId,
        'parentKind': parentKind.name,
        'installParentDir': installParentDir,
        'phase': phase.name,
        'stagingRoot': stagingRoot,
        'liveRoot': liveRoot,
        'backupRoot': backupRoot,
        if (previousAppInfoJson != null) 'previousAppInfoJson': previousAppInfoJson,
        if (expectedInstalledRelative != null)
          'expectedInstalledRelative': expectedInstalledRelative,
      };

  factory CatalogInstallTransaction.fromJson(Map<String, dynamic> json) {
    return CatalogInstallTransaction(
      localInstallId: json['localInstallId'] as String,
      catalogAppId: json['catalogAppId'] as String? ?? json['localInstallId'] as String,
      parentKind: CatalogInstallParentKind.values.firstWhere(
        (e) => e.name == json['parentKind'],
        orElse: () => CatalogInstallParentKind.installedApps,
      ),
      installParentDir: json['installParentDir'] as String,
      phase: CatalogInstallTransactionPhase.values.firstWhere(
        (e) => e.name == json['phase'],
        orElse: () => CatalogInstallTransactionPhase.preparing,
      ),
      stagingRoot: json['stagingRoot'] as String,
      liveRoot: json['liveRoot'] as String,
      backupRoot: json['backupRoot'] as String,
      previousAppInfoJson: json['previousAppInfoJson'] as Map<String, dynamic>?,
      expectedInstalledRelative: json['expectedInstalledRelative'] as String?,
    );
  }

  static Future<void> ensureTransactionsDir(String dataDir) async {
    await Directory(transactionsRoot(dataDir)).create(recursive: true);
  }

  static Future<void> write(
    String dataDir,
    CatalogInstallTransaction tx,
  ) async {
    await ensureTransactionsDir(dataDir);
    final file = File(transactionFilePath(dataDir, tx.localInstallId));
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(tx.toJson()));
  }

  static Future<void> delete(String dataDir, String localInstallId) async {
    final file = File(transactionFilePath(dataDir, localInstallId));
    if (await file.exists()) {
      await file.delete();
    }
  }

  static Future<List<CatalogInstallTransaction>> listAll(String dataDir) async {
    final dir = Directory(transactionsRoot(dataDir));
    if (!await dir.exists()) return [];
    final out = <CatalogInstallTransaction>[];
    await for (final entity in dir.list()) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      try {
        final map = jsonDecode(await entity.readAsString()) as Map<String, dynamic>;
        out.add(CatalogInstallTransaction.fromJson(map));
      } catch (_) {}
    }
    return out;
  }
}