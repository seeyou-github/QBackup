import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/domain/models/run_record.dart';
import 'package:qbackup/domain/run/progress.dart';

RunProgress _progress({
  double completedWeight = 0,
  double phaseWeight = 1,
  double? phaseFraction,
  int totalBytes = 0,
  int doneBytes = 0,
  int totalFiles = 0,
  int doneFiles = 0,
}) => RunProgress(
  phase: RunPhase.transfer,
  totalFiles: totalFiles,
  doneFiles: doneFiles,
  failedFiles: 0,
  totalBytes: totalBytes,
  doneBytes: doneBytes,
  speed: 0,
  completedWeight: completedWeight,
  phaseWeight: phaseWeight,
  phaseFraction: phaseFraction,
);

void main() {
  group('RunProgress 阶段加权', () {
    test('默认（phaseWeight=1）仍按字节口径计算', () {
      final progress = _progress(totalBytes: 200, doneBytes: 50);
      expect(progress.fraction, 0.25);
    });

    test('没有字节时退回文件数口径', () {
      final progress = _progress(totalFiles: 4, doneFiles: 3);
      expect(progress.fraction, 0.75);
    });

    test('压缩阶段占 35%：阶段内一半即整体 17.5%', () {
      final progress = _progress(
        phaseWeight: compressPhaseWeight,
        phaseFraction: 0.5,
        totalBytes: 1000,
        doneBytes: 500,
      );
      expect(progress.fraction, closeTo(0.175, 1e-9));
    });

    test('传输阶段从 35% 起算：阶段内一半即整体 67.5%', () {
      final progress = _progress(
        completedWeight: compressPhaseWeight,
        phaseWeight: transferPhaseWeight,
        phaseFraction: 0.5,
      );
      expect(progress.fraction, closeTo(0.675, 1e-9));
    });

    test('两阶段权重之和为 1，且整体进度不会越界', () {
      expect(compressPhaseWeight + transferPhaseWeight, 1);
      final done = _progress(
        completedWeight: 1,
        phaseWeight: 0,
        phaseFraction: 1,
      );
      expect(done.fraction, 1);
      final overflow = _progress(
        completedWeight: compressPhaseWeight,
        phaseWeight: transferPhaseWeight,
        phaseFraction: 2,
      );
      expect(overflow.fraction, 1);
    });

    test('phaseFraction 为空时用阶段内字节推导', () {
      final progress = _progress(
        completedWeight: compressPhaseWeight,
        phaseWeight: transferPhaseWeight,
        totalBytes: 100,
        doneBytes: 100,
      );
      expect(progress.fraction, 1);
    });

    test('copyWith 只覆盖传入字段', () {
      final progress = _progress(
        completedWeight: compressPhaseWeight,
        phaseWeight: transferPhaseWeight,
        phaseFraction: 0.5,
        totalBytes: 100,
        doneBytes: 10,
      );
      final next = progress.copyWith(doneBytes: 40);
      expect(next.doneBytes, 40);
      expect(next.phaseFraction, 0.5);
      expect(next.phaseWeight, transferPhaseWeight);
      expect(next.fraction, progress.fraction);
    });
  });
}
