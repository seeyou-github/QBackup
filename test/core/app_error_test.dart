import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/errors/app_error.dart';

void main() {
  group('AppError', () {
    test('summary 带上底层详情，便于定位', () {
      const bare = AppError(AppErrorCategory.network, code: 'webdav.network');
      expect(bare.summary, 'webdav.network');

      const detailed = AppError(
        AppErrorCategory.config,
        code: 'task.invalid',
        message: 'task.remote.invalid (path.absolute)',
      );
      expect(
        detailed.summary,
        'task.invalid · task.remote.invalid (path.absolute)',
      );

      const noCode = AppError(AppErrorCategory.internal, message: 'boom');
      expect(noCode.summary, 'internal · boom');
    });

    test('可重试分类与设计文档一致', () {
      const retryable = {
        AppErrorCategory.network,
        AppErrorCategory.server,
        AppErrorCategory.integrity,
        AppErrorCategory.conflict,
        AppErrorCategory.internal,
      };
      for (final category in AppErrorCategory.values) {
        expect(
          AppError(category).isRetryable,
          retryable.contains(category),
          reason: category.name,
        );
      }
    });

    test('toString 包含分类、错误码与信息', () {
      const error = AppError(
        AppErrorCategory.auth,
        code: 'QB-AUTH-401',
        message: 'unauthorized',
      );
      expect(error.toString(), 'AppError(auth): QB-AUTH-401 (unauthorized)');
    });
  });
}
