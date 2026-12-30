import 'dart:convert';
import 'dart:io';

import 'package:agentos_desktop/apps/model_manager/models/model_info.dart';
import 'package:agentos_runtime/agentos_runtime.dart' show ModelSource;
import 'package:flutter_test/flutter_test.dart';

/// Loads the raw entries of every built-in model catalog (assets/data/models/*.json).
List<MapEntry<String, Map<String, dynamic>>> _builtinEntries() {
  final files = Directory('assets/data/models')
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.json'))
      .toList();
  expect(files, isNotEmpty);

  final entries = <MapEntry<String, Map<String, dynamic>>>[];
  for (final file in files) {
    final decoded = jsonDecode(file.readAsStringSync());
    final models = (decoded is List
            ? decoded
            : (decoded as Map<String, dynamic>)
                .values
                .whereType<List<dynamic>>()
                .expand((e) => e))
        .cast<Map<String, dynamic>>();
    for (final model in models) {
      entries.add(MapEntry(file.path, model));
    }
  }
  return entries;
}

void main() {
  group('ModelInfo PLE (engram) table', () {
    ModelSource source(Map<String, dynamic> extra) => ModelSource.fromJson({
          'id': 'split-1',
          'name': 'Split',
          'description': 'demo',
          'parameters': '35B',
          'quantization': 'Q4_K_M',
          'sizeGB': 20.0,
          'downloadUrl': '{mirror}/demo-00001-of-00002.gguf',
          'paramsB': 35,
          'minRAMGB': 64,
          ...extra,
        });

    test('fromSource carries pleUrl / pleSizeGB and the displayed size is the total', () {
      final info = ModelInfo.fromSource(source({
        'pleUrl': '{mirror}/demo-00002-of-00002.gguf',
        'pleSizeGB': 10.0,
        'mmprojUrl': '{mirror}/mmproj.gguf',
        'mmprojSizeGB': 1.0,
      }));

      expect(info.needsPle, isTrue);
      expect(info.pleUrl, endsWith('demo-00002-of-00002.gguf'));
      expect(info.pleSizeGB, 10.0);
      // The main file alone is 20 GB; the displayed size must include the table and the projector.
      expect(info.sizeGB, 20.0);
      expect(info.size, '31.0 GB');
    });

    test('a PLE table alone (no mmproj / vocoder) still switches the displayed size to the total', () {
      final info = ModelInfo.fromSource(source({
        'pleUrl': '{mirror}/demo-00002-of-00002.gguf',
        'pleSizeGB': 10.0,
      }));

      expect(info.size, '30.0 GB');
    });

    test('models without a PLE table are unaffected', () {
      final info = ModelInfo.fromSource(source({}));

      expect(info.needsPle, isFalse);
      expect(info.pleUrl, isNull);
      expect(info.pleSizeGB, isNull);
      expect(info.size, '20.0 GB');
    });
  });

  group('built-in model catalogs: PLE (engram) table', () {
    test('pleUrl and pleSizeGB always come as a pair, and the table is a different file', () {
      for (final entry in _builtinEntries()) {
        final model = entry.value;
        final reason = '${entry.key}: ${model['id']}';
        final hasUrl = (model['pleUrl'] as String?)?.isNotEmpty ?? false;
        final size = model['pleSizeGB'];

        expect(size != null, hasUrl, reason: '$reason: pleUrl / pleSizeGB must be paired');
        if (hasUrl) {
          expect(size, isA<num>(), reason: reason);
          expect(size as num, greaterThan(0), reason: reason);
          expect(model['pleUrl'], isNot(model['downloadUrl']), reason: reason);
          expect(model['pleUrl'] as String, startsWith('{mirror}/'), reason: reason);
        }
      }
    });

    test('qwen4-35b-a3b uses the unsloth release (weights shard + engram shard + mmproj-F16)', () {
      final qwen4 = _builtinEntries()
          .map((e) => e.value)
          .where((m) => (m['id'] as String).startsWith('qwen4-35b-a3b-'))
          .toList();

      expect(
        qwen4.map((m) => m['id']).toSet(),
        {'qwen4-35b-a3b-q4_k_m', 'qwen4-35b-a3b-q8_0'},
      );

      const repo = 'unsloth/Qwen4-35B-A3B-GGUF';
      const dirs = {
        'qwen4-35b-a3b-q4_k_m': ('UD-Q4_K_M', 'Qwen4-35B-A3B-UD-Q4_K_M'),
        'qwen4-35b-a3b-q8_0': ('Q8_0', 'Qwen4-35B-A3B-Q8_0'),
      };
      for (final model in qwen4) {
        final id = model['id'] as String;
        final (dir, stem) = dirs[id]!;
        const base = '{mirror}/$repo/resolve/main';

        expect(model['repoId'], repo, reason: id);
        expect(model['downloadUrl'], '$base/$dir/$stem-00001-of-00002.gguf', reason: id);
        expect(model['pleUrl'], '$base/$dir/$stem-00002-of-00002.gguf', reason: id);
        expect(model['mmprojUrl'], '$base/mmproj-F16.gguf', reason: id);
        expect(model['pleSizeGB'], isA<num>(), reason: id);

        // The alias stays qwen4-35b-a3b (the quantization suffix is stripped from the id), so API clients and user
        // settings keep working after the switch.
        expect(model['name'], 'qwen4-35b-a3b', reason: id);
      }
    });
  });
}
