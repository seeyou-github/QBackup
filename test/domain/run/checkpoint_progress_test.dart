import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/domain/models/run_record.dart';
import 'package:qbackup/domain/run/checkpoint.dart';
import 'package:qbackup/domain/run/progress.dart';

void main() {
  group('RunCheckpoint', () {
    test('complete 清除同路径失败标记', () {
      final cp = RunCheckpoint()
        ..fail('a.txt', 'io.local')
        ..complete('a.txt');
      expect(cp.completedPaths, {'a.txt'});
      expect(cp.failedPaths, isEmpty);
    });

    test('JSON 往返（completed 排序）', () {
      final cp = RunCheckpoint()
        ..complete('b.txt')
        ..complete('a.txt')
        ..fail('c.txt', 'net.timeout');
      final json = cp.toJson();
      expect(json['completed'], ['a.txt', 'b.txt']);

      final restored = RunCheckpoint.fromJson(json);
      expect(restored.completedPaths, {'a.txt', 'b.txt'});
      expect(restored.failedPaths, {'c.txt': 'net.timeout'});
    });

    test('fromJson 容忍缺失/异常类型', () {
      final cp = RunCheckpoint.fromJson({
        'completed': 'oops',
        'failed': {'x': 42},
      });
      expect(cp.completedPaths, isEmpty);
      expect(cp.failedPaths, {'x': '42'});
    });
  });

  group('ProgressAggregator', () {
    test('字节优先的进度比例与 ETA', () {
      var now = DateTime.utc(2026, 12, 1);
      final aggregator = ProgressAggregator(clock: () => now)
        ..begin(phase: RunPhase.transfer, files: 4, bytes: 1000);

      aggregator.addBytes(250);
      now = now.add(const Duration(seconds: 5));
      aggregator.addBytes(250);

      final snapshot = aggregator.snapshot();
      expect(snapshot.fraction, 0.5);
      expect(snapshot.doneBytes, 500);
      // 展示用 1 秒平均：只有最后那一笔落在窗口里。
      expect(snapshot.speed, closeTo(250, 0.001));
      // ETA 用 5 秒平滑：两笔都在窗口里，500/5s = 100 B/s。
      expect(snapshot.smoothSpeed, closeTo(100, 0.001));
      expect(snapshot.eta, const Duration(seconds: 5));
    });

    test('setDoneBytes 用绝对值收口，重试回退不重复计数', () {
      var now = DateTime.utc(2026, 12, 1);
      final aggregator = ProgressAggregator(clock: () => now)
        ..begin(phase: RunPhase.transfer, files: 2, bytes: 1000);

      aggregator.setDoneBytes(400);
      expect(aggregator.doneBytes, 400);

      // 重试：同一文件的累计值回退，已完成字节跟着回退，不累加成 800。
      aggregator.setDoneBytes(100);
      expect(aggregator.doneBytes, 100);

      aggregator.setDoneBytes(400);
      expect(aggregator.doneBytes, 400);
      // 回退不产生负采样，速度仍为正。
      expect(aggregator.speed, greaterThan(0));
    });

    test('无字节时按文件数计算比例', () {
      final aggregator = ProgressAggregator()
        ..begin(phase: RunPhase.transfer, files: 4, bytes: 0)
        ..fileDone()
        ..fileDone()
        ..fileFailed();
      final snapshot = aggregator.snapshot();
      expect(snapshot.fraction, 0.5);
      expect(snapshot.failedFiles, 1);
      expect(snapshot.eta, isNull);
    });

    test('速度按滑动窗口剔除过期采样', () {
      var now = DateTime.utc(2026, 12, 1);
      final aggregator = ProgressAggregator(
        sampleWindow: const Duration(seconds: 5),
        clock: () => now,
      )..begin(phase: RunPhase.transfer, files: 1, bytes: 10000);
      aggregator.addBytes(1000);
      now = now.add(const Duration(seconds: 6));
      aggregator.addBytes(100);
      // 1 秒窗口里只剩第二笔；5 秒平滑窗口同样剔掉了过期采样。
      expect(aggregator.speed, closeTo(100, 0.001));
      expect(aggregator.smoothSpeed, closeTo(20, 0.001));
    });
  });
}
