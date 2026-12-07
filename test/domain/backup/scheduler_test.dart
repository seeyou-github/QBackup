import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/domain/backup/bundle.dart';
import 'package:qbackup/domain/backup/scheduler.dart';

class _MemoryStateStore implements AutoBackupStateStore {
  AutoBackupState state = AutoBackupState.empty;
  int saves = 0;

  @override
  Future<AutoBackupState> load() async => state;

  @override
  Future<void> save(AutoBackupState value) async {
    state = value;
    saves++;
  }
}

/// 可手动触发的定时器：记录延迟，由测试决定何时 fire。
class _FakeTimer implements BackupTimer {
  _FakeTimer(this.delay, this.callback);

  final Duration delay;
  final void Function() callback;
  bool cancelled = false;

  @override
  void cancel() => cancelled = true;
}

class _Timers {
  final List<_FakeTimer> created = [];

  BackupTimer factory(Duration delay, void Function() callback) {
    final timer = _FakeTimer(delay, callback);
    created.add(timer);
    return timer;
  }

  _FakeTimer get latest => created.last;

  Future<void> fireLatest() async {
    final timer = created.last;
    if (timer.cancelled) return;
    timer.callback();
    // 让 runNow 里的 await 链跑完
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
  }
}

BackupBundle _bundle({String settings = 'a'}) => BackupBundle(
  manifest: BackupManifest(
    schemaVersion: BackupBundle.currentSchemaVersion,
    appVersion: '0.1.0',
    platform: 'windows',
    exportedAt: DateTime.utc(2026, 12, 2),
    scope: {BackupScope.settings},
  ),
  settings: {'verify.mode': settings},
);

void main() {
  late _MemoryStateStore state;
  late _Timers timers;
  late List<BackupBundle> uploaded;
  late String currentSetting;
  late DateTime now;
  late AutoBackupScheduler scheduler;

  setUp(() {
    state = _MemoryStateStore();
    timers = _Timers();
    uploaded = [];
    currentSetting = 'a';
    now = DateTime.utc(2026, 12, 2, 9);
    scheduler = AutoBackupScheduler(
      stateStore: state,
      snapshot: () async => _bundle(settings: currentSetting),
      upload: (bundle) async => uploaded.add(bundle),
      clock: () => now,
      timerFactory: timers.factory,
    );
  });

  tearDown(() => scheduler.dispose());

  test('变更后等满防抖窗口才上传一次', () async {
    scheduler.markChanged();
    scheduler.markChanged();
    scheduler.markChanged();

    expect(timers.created, hasLength(3));
    // 前两个已被重置
    expect(timers.created[0].cancelled, isTrue);
    expect(timers.created[1].cancelled, isTrue);
    expect(timers.created[2].delay, const Duration(seconds: 30));
    expect(uploaded, isEmpty);

    await timers.fireLatest();

    expect(uploaded, hasLength(1));
    expect(state.saves, 1);
    expect(state.state.lastUploadedAt, DateTime.utc(2026, 12, 2, 9));
  });

  test('内容未变时跳过重复上传', () async {
    await scheduler.runNow();
    expect(uploaded, hasLength(1));

    // 过了最小间隔才有机会比对内容：间隔内会先 deferred（见下一个用例）。
    now = now.add(const Duration(minutes: 11));
    final again = await scheduler.runNow();
    expect(again, AutoBackupOutcome.skippedUnchanged);
    expect(uploaded, hasLength(1));

    currentSetting = 'b';
    final changed = await scheduler.runNow();
    expect(changed, AutoBackupOutcome.uploaded);
    expect(uploaded, hasLength(2));
  });

  test('最小间隔内不重复上传，改动排到间隔末尾', () async {
    await scheduler.runNow();
    expect(uploaded, hasLength(1));

    now = now.add(const Duration(minutes: 1));
    expect(await scheduler.runNow(), AutoBackupOutcome.deferred);
    expect(uploaded, hasLength(1));
    // 排到「距上次上传刚好满 minGap」的那一刻。
    expect(timers.latest.delay, const Duration(minutes: 9));

    // 时间走到间隔末尾：这次才真比对，内容没变就跳过。
    now = now.add(const Duration(minutes: 9));
    expect(await scheduler.runNow(), AutoBackupOutcome.skippedUnchanged);
    expect(uploaded, hasLength(1));
  });

  test('启动补备：无历史时安排，24 小时内不重复', () async {
    expect(await scheduler.start(), isTrue);
    expect(timers.latest.delay, const Duration(minutes: 1));

    await timers.fireLatest();
    expect(uploaded, hasLength(1));

    expect(await scheduler.start(), isFalse);
    expect(timers.created, hasLength(1));
  });

  test('距上次超过 24 小时会再次安排补备', () async {
    await scheduler.runNow();
    now = DateTime.utc(2026, 12, 3, 10);

    expect(await scheduler.start(), isTrue);
  });

  test('暂停期间不执行，恢复后补一次', () async {
    scheduler.pause();
    scheduler.markChanged();

    expect(timers.created, isEmpty);
    expect(await scheduler.runNow(), AutoBackupOutcome.skippedPaused);

    scheduler.resume();

    expect(timers.created, hasLength(1));
    await timers.fireLatest();
    expect(uploaded, hasLength(1));
  });

  test('暂停期间无变更时恢复不触发', () async {
    scheduler.pause();
    scheduler.resume();

    expect(timers.created, isEmpty);
  });

  test('上传失败不抛出，返回 failed 且不记录状态', () async {
    final failing = AutoBackupScheduler(
      stateStore: state,
      snapshot: () async => _bundle(),
      upload: (bundle) async => throw StateError('boom'),
      clock: () => now,
      timerFactory: timers.factory,
    );
    addTearDown(failing.dispose);

    expect(await failing.runNow(), AutoBackupOutcome.failed);
    expect(state.saves, 0);
    expect(state.state.digest, isNull);
  });

  test('汇总失败同样按 failed 处理', () async {
    final failing = AutoBackupScheduler(
      stateStore: state,
      snapshot: () async => throw StateError('db'),
      upload: (bundle) async => uploaded.add(bundle),
      clock: () => now,
      timerFactory: timers.factory,
    );
    addTearDown(failing.dispose);

    expect(await failing.runNow(), AutoBackupOutcome.failed);
    expect(uploaded, isEmpty);
  });

  test('dispose 后不再安排也不执行', () async {
    scheduler.dispose();
    scheduler.markChanged();
    await scheduler.start();

    expect(timers.created, isEmpty);
    expect(await scheduler.runNow(), AutoBackupOutcome.skippedPaused);
  });

  test('摘要与上次一致时不清空已有状态', () async {
    await scheduler.runNow();
    final first = state.state;
    now = now.add(const Duration(minutes: 11));
    expect(await scheduler.runNow(), AutoBackupOutcome.skippedUnchanged);

    expect(state.state.lastUploadedAt, first.lastUploadedAt);
    expect(state.state.digest, first.digest);
  });
}
