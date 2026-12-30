import 'dart:convert';
import 'dart:io';

import 'package:agentos_desktop/apps/model_manager/models/model_info.dart';
import 'package:agentos_desktop/services/remote/model/remote_model_dto.dart';
import 'package:agentos_runtime/agentos_runtime.dart'
    show AppModelRecord, ModelSource, RemoteModelRecord;
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('RemoteModelDto.maxOutputTokens', () {
    Map<String, dynamic> json(Object? maxOutputTokens) => {
      'id': 'platform-1',
      'name': 'platform-model',
      'contextWindowSize': 128000,
      if (maxOutputTokens != null) 'maxOutputTokens': maxOutputTokens,
    };

    test('平台返回正整数时保留', () {
      final dto = RemoteModelDto.fromJson(json(8192));

      expect(dto.contextWindowSize, 128000);
      expect(dto.maxOutputTokens, 8192);
    });

    test('字符串数字同样可解析', () {
      expect(RemoteModelDto.fromJson(json('4096')).maxOutputTokens, 4096);
    });

    test('缺失、非正数或无法解析时为 null', () {
      expect(RemoteModelDto.fromJson(json(null)).maxOutputTokens, isNull);
      expect(RemoteModelDto.fromJson(json(0)).maxOutputTokens, isNull);
      expect(RemoteModelDto.fromJson(json(-1)).maxOutputTokens, isNull);
      expect(RemoteModelDto.fromJson(json('big')).maxOutputTokens, isNull);
    });
  });

  group('ModelInfo.maxOutputTokens', () {
    test('平台远端 DTO 映射到 ModelInfo', () {
      final info = ModelInfo.fromRemoteModelDto(
        RemoteModelDto.fromJson({
          'id': 'platform-1',
          'name': 'platform-model',
          'contextWindowSize': 128000,
          'maxOutputTokens': 8192,
        }),
        baseUrl: 'https://platform.example/v1',
      );

      expect(info.contextSize, 128000);
      expect(info.maxOutputTokens, 8192);
    });

    test('远端记录往返：toRemoteRecord / fromRemoteRecord', () {
      final info = ModelInfo(
        id: 'custom-1',
        name: 'custom-model',
        description: '',
        size: '',
        parameters: '',
        isRemote: true,
        baseUrl: 'https://example.test/v1',
        contextSize: 32768,
        maxOutputTokens: 4096,
      );

      final record = info.toRemoteRecord();
      expect(record.contextSize, 32768);
      expect(record.maxOutputTokens, 4096);

      final restored = ModelInfo.fromRemoteRecord(record);
      expect(restored.contextSize, 32768);
      expect(restored.maxOutputTokens, 4096);
      expect(restored.toRemoteJson()['maxOutputTokens'], 4096);
    });

    test('自定义模型留空时 maxOutputTokens 为 null', () {
      final info = ModelInfo(
        id: 'custom-2',
        name: 'custom-model-2',
        description: '',
        size: '',
        parameters: '',
        isRemote: true,
        contextSize: 4096,
      );

      expect(info.maxOutputTokens, isNull);
      expect(info.toRemoteRecord().maxOutputTokens, isNull);
      expect(ModelInfo.fromRemoteRecord(info.toRemoteRecord()).maxOutputTokens,
          isNull);
    });

    test('应用模型记录往返：toAppModelRecord / fromAppModelRecord', () {
      const record = AppModelRecord(
        id: 'app-1',
        name: 'app-model',
        contextSize: 65536,
        maxOutputTokens: 16384,
        appBundleId: 'com.example.app',
        appName: 'Example',
      );

      final info = ModelInfo.fromAppModelRecord(record);
      expect(info.maxOutputTokens, 16384);

      final back = info.toAppModelRecord();
      expect(back.contextSize, 65536);
      expect(back.maxOutputTokens, 16384);
    });

    test('RemoteModelRecord 保存的值在列表重载后保持', () {
      const record = RemoteModelRecord(
        id: 'r-1',
        name: 'r',
        contextSize: 8192,
        maxOutputTokens: 2048,
      );

      expect(ModelInfo.fromRemoteRecord(record).maxOutputTokens, 2048);
    });

    test('内置本地模型：配置值缺省时为 null（对外值由运行时按上下文推算）', () {
      ModelSource source(Map<String, dynamic> extra) => ModelSource.fromJson({
        'id': 'builtin-1',
        'name': 'Builtin',
        'description': 'demo',
        'parameters': '1B',
        'quantization': 'Q4',
        'sizeGB': 1.0,
        'downloadUrl': '{mirror}/demo.gguf',
        'paramsB': 1,
        'minRAMGB': 2,
        ...extra,
      });

      final withDefault = ModelInfo.fromSource(source({'context_size': 8192}));
      expect(withDefault.contextSize, 8192);
      expect(withDefault.maxOutputTokens, isNull);

      final explicit = ModelInfo.fromSource(
        source({'context_size': 32768, 'max_output_tokens': 4096}),
      );
      expect(explicit.contextSize, 32768);
      expect(explicit.maxOutputTokens, 4096);
    });

    test('内置模型配置文件：只有 chat 模型配置 max_output_tokens，且不超过上下文的一半', () {
      final files = Directory('assets/data/models')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.json'))
          .toList();
      expect(files, isNotEmpty);

      for (final file in files) {
        final decoded = jsonDecode(file.readAsStringSync());
        final models = (decoded is List
                ? decoded
                : (decoded as Map<String, dynamic>).values
                    .whereType<List<dynamic>>()
                    .expand((e) => e))
            .cast<Map<String, dynamic>>();
        expect(models, isNotEmpty, reason: file.path);

        for (final model in models) {
          final reason = '${file.path}: ${model['id']}';
          if (model['task'] == 'chat') {
            final maxOutput = model['max_output_tokens'];
            final context = model['context_size'] as int;
            expect(maxOutput, isA<int>(), reason: '$reason 缺少 max_output_tokens');
            expect(maxOutput as int, greaterThan(0), reason: reason);
            // Input and output share the context window; the max output cannot fill the entire window.
            expect(maxOutput, lessThanOrEqualTo(context ~/ 2), reason: reason);
          } else {
            // embedding / asr / tts / decision do not generate text; they are not configured and not returned externally.
            expect(model.containsKey('max_output_tokens'), isFalse, reason: reason);
          }
        }
      }
    });
  });
}
