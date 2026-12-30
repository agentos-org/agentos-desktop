import 'package:agentos_desktop/apps/model_manager/models/model_info.dart';
import 'package:agentos_desktop/services/remote/model/remote_model_dto.dart';
import 'package:agentos_runtime/agentos_runtime.dart' show RemoteModelRecord;
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Map<String, dynamic> json(Object? description) => {
        'id': 'binding-1',
        'name': 'gpt-x',
        'billingType': 'in plan',
        if (description != null) 'description': description,
      };

  ModelInfo fromServer(Object? description) =>
      ModelInfo.fromRemoteModelDto(RemoteModelDto.fromJson(json(description)));

  group('system model description from the server', () {
    test('is stored as an empty string whatever the server sends', () {
      for (final received in <Object?>[
        'A fast model',
        '  padded  ',
        '',
        '   ',
        123,
        true,
        ['a', 'b'],
        {'zh': '中文', 'en': 'English'},
        null,
      ]) {
        final info = fromServer(received);

        expect(info.description, '', reason: 'received: $received');
        expect(info.descriptionZh, '', reason: 'received: $received');
        expect(info.localizedDescription, '', reason: 'received: $received');
      }
    });

    test('the other fields of the model are still read', () {
      final info = fromServer('A fast model');

      expect(info.id, 'binding-1');
      expect(info.name, 'gpt-x');
      expect(info.isRemote, isTrue);
    });

    test('stays empty after the cache round trip', () {
      final record = fromServer('A fast model').toRemoteRecord();

      expect(record.description, '');
      expect(ModelInfo.fromRemoteRecord(record).description, '');
    });
  });

  group('ModelInfo.fromRemoteRecord', () {
    const record = RemoteModelRecord(
      id: 'r-1',
      name: 'r',
      description: 'A note',
    );

    test('keeps the description by default (custom remote models)', () {
      expect(ModelInfo.fromRemoteRecord(record).description, 'A note');
    });

    test('drops it when restoring the platform model cache', () {
      final info = ModelInfo.fromRemoteRecord(record, keepDescription: false);

      expect(info.description, '');
      expect(info.id, 'r-1');
      expect(info.name, 'r');
    });
  });
}
