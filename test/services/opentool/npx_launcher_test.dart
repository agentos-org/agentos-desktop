import 'package:agentos_desktop/services/opentool/npx_launcher.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('rejects install argv that does not start with npx', () async {
    const launcher = NpxLauncher();
    await expectLater(
      launcher.runSkillInstallArgv(['node', 'skills']),
      throwsA(isA<NpxLaunchException>()),
    );
  });
}
