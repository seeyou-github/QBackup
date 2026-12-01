import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/app/providers.dart';
import 'package:qbackup/data/db/app_database.dart';
import 'package:qbackup/data/repos/settings_repository.dart';
import 'package:qbackup/data/verify/matrix.dart';
import 'package:qbackup/features/profile/application/verify_mode_controller.dart';

/// 借用 provider 拿到 Ref，验证扩展方法在运行期可用。
final _refProbe = Provider<VerifyMode>((ref) => ref.verifyMode);

void main() {
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
  });

  tearDown(() => db.close());

  test('默认 fast', () async {
    expect(await container.read(verifyModeProvider.future), VerifyMode.fast);
  });

  test('set 写入 Settings 表并在新容器里读回', () async {
    await container.read(verifyModeProvider.future);
    await container.read(verifyModeProvider.notifier).set(VerifyMode.strict);
    expect(container.read(verifyModeProvider).value, VerifyMode.strict);
    expect(
      await SettingsRepository(db).getString(verifyModeSettingKey),
      'strict',
    );

    final fresh = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(fresh.dispose);
    expect(await fresh.read(verifyModeProvider.future), VerifyMode.strict);
  });

  test('无法识别的值退回 fast', () async {
    await SettingsRepository(db).setString(verifyModeSettingKey, 'nonsense');

    expect(await container.read(verifyModeProvider.future), VerifyMode.fast);
  });

  test('读取设置抛错时退回 fast', () async {
    await db.close();

    expect(await container.read(verifyModeProvider.future), VerifyMode.fast);
    // 恢复一个可用连接，避免 tearDown 再次关闭时报错
    db = AppDatabase(executor: NativeDatabase.memory());
  });

  test('未加载完成时同步快照按 fast', () {
    // 不 await future，此时状态仍是 loading
    expect(container.read(_refProbe), VerifyMode.fast);
  });

  test('加载完成后同步快照反映设置', () async {
    await container.read(verifyModeProvider.notifier).set(VerifyMode.strict);

    expect(container.read(_refProbe), VerifyMode.strict);
  });

  group('parseVerifyMode', () {
    test('已知值原样返回', () {
      expect(parseVerifyMode('fast'), VerifyMode.fast);
      expect(parseVerifyMode('strict'), VerifyMode.strict);
    });

    test('null/空/未知值退回 fast', () {
      expect(parseVerifyMode(null), VerifyMode.fast);
      expect(parseVerifyMode(''), VerifyMode.fast);
      expect(parseVerifyMode('STRICT'), VerifyMode.fast);
    });
  });
}
