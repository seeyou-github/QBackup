import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/domain/models/run_record.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/run/state_machine.dart';

void main() {
  test('直连正常路径 idle→…→finalize', () {
    final machine = RunStateMachine();
    machine.start();
    expect(machine.status, RunStatus.running);
    expect(machine.phase, RunPhase.preflight);

    machine.preflightOk();
    expect(machine.phase, RunPhase.scan);
    machine.scanOk();
    expect(machine.phase, RunPhase.plan);

    machine.planOk(hasChanges: true, mode: TransferMode.direct);
    expect(machine.phase, RunPhase.transfer);
    machine.transferOk();
    expect(machine.phase, RunPhase.verify);
    machine.verifyOk();
    expect(machine.phase, RunPhase.finalize);

    machine.finish(partial: false);
    expect(machine.status, RunStatus.success);
    expect(machine.isTerminal, isTrue);
  });

  test('无变更直接进入 finalize', () {
    final machine = RunStateMachine();
    machine
      ..start()
      ..preflightOk()
      ..scanOk()
      ..planOk(hasChanges: false, mode: TransferMode.direct);
    expect(machine.phase, RunPhase.finalize);
    machine.finish(partial: false);
    expect(machine.status, RunStatus.success);
  });

  test('压缩模式先经过 compress 阶段', () {
    final machine = RunStateMachine();
    machine
      ..start()
      ..preflightOk()
      ..scanOk()
      ..planOk(hasChanges: true, mode: TransferMode.compress);
    expect(machine.phase, RunPhase.compress);
    machine.compressOk();
    expect(machine.phase, RunPhase.transfer);
  });

  test('部分失败 finish(partial: true)', () {
    final machine = RunStateMachine()
      ..start()
      ..preflightOk()
      ..scanOk()
      ..planOk(hasChanges: true, mode: TransferMode.direct)
      ..transferOk()
      ..verifyOk()
      ..finish(partial: true);
    expect(machine.status, RunStatus.partial);
  });

  test('非当前阶段推进抛 StateError', () {
    final machine = RunStateMachine();
    expect(() => machine.scanOk(), throwsStateError);
    machine.start();
    expect(() => machine.transferOk(), throwsStateError);
  });

  test('取消与失败从任意非终态生效，终态保持不变', () {
    final machine = RunStateMachine()
      ..start()
      ..preflightOk();
    machine.cancel();
    expect(machine.status, RunStatus.cancelled);
    machine.fail();
    expect(machine.status, RunStatus.cancelled);
  });

  test('被杀→interrupted→resume/abandon', () {
    final machine = RunStateMachine()
      ..start()
      ..preflightOk()
      ..scanOk();
    machine.appKilled();
    expect(machine.status, RunStatus.interrupted);

    machine.resume();
    expect(machine.status, RunStatus.running);
    expect(machine.phase, RunPhase.scan);

    machine.appKilled();
    machine.abandon();
    expect(machine.status, RunStatus.cancelled);
  });

  test('非 interrupted 不能 resume/abandon', () {
    expect(() => RunStateMachine().resume(), throwsStateError);
    expect(() => RunStateMachine().abandon(), throwsStateError);
  });
}
