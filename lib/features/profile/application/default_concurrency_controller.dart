import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../domain/models/task.dart';

/// 设置键：新建任务的默认并发。
const defaultConcurrencySettingKey = 'transfer.defaultConcurrency';

/// 全局默认并发（设计文档 §8.2 `transferConcurrency`）：新建任务时作为初值。
///
/// 只影响新建任务的表单初值；已保存任务仍用各自配置。
class DefaultConcurrencyController extends AsyncNotifier<int> {
  @override
  Future<int> build() async {
    try {
      final raw = await ref
          .watch(settingsRepositoryProvider)
          .getString(defaultConcurrencySettingKey);
      return parseDefaultConcurrency(raw);
    } on Object {
      return const Concurrency().upload;
    }
  }

  Future<void> set(int value) async {
    final clamped = value.clamp(Concurrency.min, Concurrency.max);
    try {
      await future;
    } on Object {
      // 忽略：读取失败也允许写入
    }
    state = AsyncData(clamped);
    await ref
        .read(settingsRepositoryProvider)
        .setString(defaultConcurrencySettingKey, '$clamped');
  }
}

final defaultConcurrencyProvider =
    AsyncNotifierProvider<DefaultConcurrencyController, int>(
      DefaultConcurrencyController.new,
    );

extension DefaultConcurrencyRef on Ref {
  /// 同步快照：未加载完成时用领域默认值。
  int get defaultConcurrency =>
      read(defaultConcurrencyProvider).value ?? const Concurrency().upload;
}

extension DefaultConcurrencyWidgetRef on WidgetRef {
  /// 表单初始化用：与 [DefaultConcurrencyRef.defaultConcurrency] 同义。
  int get defaultConcurrency =>
      read(defaultConcurrencyProvider).value ?? const Concurrency().upload;
}

int parseDefaultConcurrency(String? raw) {
  final value = int.tryParse(raw ?? '');
  if (value == null) return const Concurrency().upload;
  return value.clamp(Concurrency.min, Concurrency.max);
}
