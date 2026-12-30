import 'package:agentos_desktop/apps/model_manager/widgets/name_avatar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('avatarInitials', () {
    test('多个单词取前两个单词的首字母并大写', () {
      expect(avatarInitials('MLX Model Manager'), 'MM');
      expect(avatarInitials('demo app'), 'DA');
      expect(avatarInitials('text-embedding-3-small'), 'TE');
    });

    test('单个单词只取一个字母', () {
      expect(avatarInitials('Notes'), 'N');
      expect(avatarInitials('AgentOS'), 'A');
    });

    test('以数字开头的词不参与首字母', () {
      expect(avatarInitials('qwen3-8b-4bit'), 'Q');
      expect(avatarInitials('gpt-4o-mini'), 'GM');
      expect(avatarInitials('Llama-3.1-8B-Instruct'), 'LI');
    });

    test('没有字母开头的词时取首个字母或数字', () {
      expect(avatarInitials('3dmodel'), '3');
      expect(avatarInitials('123'), '1');
    });

    test('汉字 / 假名 / 谚文只取第一个字', () {
      expect(avatarInitials('通义千问'), '通');
      expect(avatarInitials('チャット'), 'チ');
      expect(avatarInitials('한국어 모델'), '한');
      expect(avatarInitials('通义 Qwen'), '通');
    });

    test('忽略开头的标点与空白，后面的汉字不参与拼接', () {
      expect(avatarInitials('  _foo bar'), 'FB');
      expect(avatarInitials('Qwen 通义'), 'Q');
    });

    test('空串或没有任何字母数字时返回问号', () {
      expect(avatarInitials(''), '?');
      expect(avatarInitials('   '), '?');
      expect(avatarInitials('---'), '?');
    });

    test('结果最多两个字符', () {
      for (final name in ['a b c d', 'Alpha Beta Gamma', 'x-y-z']) {
        expect(avatarInitials(name).runes.length, lessThanOrEqualTo(2));
      }
    });
  });

  group('图标配色', () {
    test('应用色板与模型色板互不相交，保证两者始终有区分度', () {
      final appColors = appAvatarPalette.map((c) => c.toARGB32()).toSet();
      final modelColors = modelAvatarPalette.map((c) => c.toARGB32()).toSet();
      expect(appColors.intersection(modelColors), isEmpty);
    });

    test('任意 key 选出的应用渐变与模型渐变都不相同', () {
      for (var i = 0; i < 200; i++) {
        final app = appAvatarColors('com.vendor.app$i');
        final model = modelAvatarColors('model-$i');
        expect(app.first, isNot(model.first));
        expect(app.last, isNot(model.last));
      }
    });

    test('同一个 key 每次得到相同颜色，不同 key 能覆盖多种颜色', () {
      expect(appAvatarColors('com.a'), appAvatarColors('com.a'));
      expect(modelAvatarColors('abc123'), modelAvatarColors('abc123'));

      final used = {
        for (var i = 0; i < 100; i++) modelAvatarColors('id-$i').first,
      };
      expect(used.length, greaterThan(1));
    });
  });

  testWidgets('NameAvatar 居中显示字母', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: NameAvatar(
              name: 'MLX Model Manager',
              size: 36,
              radius: 10,
              colors: appAvatarColors('com.a'),
            ),
          ),
        ),
      ),
    );

    expect(find.text('MM'), findsOneWidget);
    expect(tester.getSize(find.byType(NameAvatar)), const Size(36, 36));
  });
}
