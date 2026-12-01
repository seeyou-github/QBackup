import 'package:flutter_test/flutter_test.dart';

import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/domain/retry/retry_policy.dart';

void main() {
  group('backoffDelay', () {
    test('grows exponentially and caps at the max delay', () {
      expect(backoffDelay(1, jitter: () => 1), const Duration(seconds: 1));
      expect(backoffDelay(2, jitter: () => 1), const Duration(seconds: 2));
      expect(backoffDelay(3, jitter: () => 1), const Duration(seconds: 4));
      expect(backoffDelay(8, jitter: () => 1), const Duration(seconds: 60));
    });

    test('applies ±25% jitter bounds', () {
      expect(backoffDelay(3, jitter: () => 0.75).inMilliseconds, 3000);
      expect(backoffDelay(3, jitter: () => 1.25).inMilliseconds, 5000);
    });
  });

  group('RetryPolicy.execute', () {
    test('retries network errors and rethrows after max attempts', () async {
      var calls = 0;
      final delays = <Duration>[];
      final policy = RetryPolicy(
        maxAttempts: 3,
        jitter: () => 1,
        sleep: (delay) async => delays.add(delay),
      );

      await expectLater(
        policy.execute<void>((attempt) async {
          calls++;
          throw const AppError(
            AppErrorCategory.network,
            code: 'webdav.network',
          );
        }),
        throwsA(isA<AppError>()),
      );

      expect(calls, 3);
      expect(delays, [const Duration(seconds: 1), const Duration(seconds: 2)]);
    });

    test('does not retry auth errors', () async {
      var calls = 0;
      final policy = RetryPolicy(sleep: (_) async {});

      await expectLater(
        policy.execute<void>((attempt) async {
          calls++;
          throw const AppError(AppErrorCategory.auth, code: 'webdav.401');
        }),
        throwsA(isA<AppError>()),
      );
      expect(calls, 1);
    });

    test('server errors stop after the server attempt limit', () async {
      var calls = 0;
      final policy = RetryPolicy(
        maxAttempts: 5,
        serverAttempts: 3,
        sleep: (_) async {},
      );

      await expectLater(
        policy.execute<void>((attempt) async {
          calls++;
          throw const AppError(AppErrorCategory.server, code: 'webdav.500');
        }),
        throwsA(isA<AppError>()),
      );
      expect(calls, 3);
    });

    test('honors Retry-After from rate limiting responses', () async {
      final delays = <Duration>[];
      final policy = RetryPolicy(
        jitter: () => 1,
        sleep: (delay) async => delays.add(delay),
      );

      final result = await policy.execute<int>((attempt) async {
        if (attempt == 1) {
          throw const AppError(
            AppErrorCategory.server,
            code: 'webdav.rateLimited',
            retryAfter: Duration(seconds: 7),
          );
        }
        return 42;
      });

      expect(result, 42);
      expect(delays.single, const Duration(seconds: 7));
    });

    test('conflicts retry at most twice', () async {
      var calls = 0;
      final policy = RetryPolicy(conflictAttempts: 2, sleep: (_) async {});

      await expectLater(
        policy.execute<void>((attempt) async {
          calls++;
          throw const AppError(AppErrorCategory.conflict, code: 'webdav.423');
        }),
        throwsA(isA<AppError>()),
      );
      expect(calls, 3);
    });

    test('integrity errors retry once', () async {
      var calls = 0;
      final policy = RetryPolicy(integrityAttempts: 1, sleep: (_) async {});

      await expectLater(
        policy.execute<void>((attempt) async {
          calls++;
          throw const AppError(
            AppErrorCategory.integrity,
            code: 'verify.mismatch',
          );
        }),
        throwsA(isA<AppError>()),
      );
      expect(calls, 2);
    });

    test('succeeds on the first attempt without sleeping', () async {
      var calls = 0;
      final delays = <Duration>[];
      final policy = RetryPolicy(sleep: (delay) async => delays.add(delay));

      final result = await policy.execute<int>((attempt) async {
        calls++;
        return 7;
      });

      expect(result, 7);
      expect(calls, 1);
      expect(delays, isEmpty);
    });

    test('non-AppError failures are not retried', () async {
      var calls = 0;
      final policy = RetryPolicy(sleep: (_) async {});

      await expectLater(
        policy.execute<void>((attempt) async {
          calls++;
          throw StateError('boom');
        }),
        throwsA(isA<StateError>()),
      );
      expect(calls, 1);
    });

    test('Retry-After is clamped to maxDelay', () async {
      final delays = <Duration>[];
      final policy = RetryPolicy(
        maxDelay: const Duration(seconds: 5),
        sleep: (delay) async => delays.add(delay),
      );

      await expectLater(
        policy.execute<void>((attempt) async {
          throw const AppError(
            AppErrorCategory.server,
            code: 'webdav.rateLimited',
            retryAfter: Duration(minutes: 2),
          );
        }),
        throwsA(isA<AppError>()),
      );
      expect(delays.first, const Duration(seconds: 5));
    });

    test('tls, disk and permission errors fail fast', () async {
      for (final category in [
        AppErrorCategory.tls,
        AppErrorCategory.disk,
        AppErrorCategory.permission,
        AppErrorCategory.guard,
      ]) {
        var calls = 0;
        final policy = RetryPolicy(sleep: (_) async {});
        await expectLater(
          policy.execute<void>((attempt) async {
            calls++;
            throw AppError(category, code: 'x.${category.name}');
          }),
          throwsA(isA<AppError>()),
        );
        expect(calls, 1, reason: '${category.name} 不应重试');
      }
    });
  });

  group('StallWatchdog', () {
    test('flags a stall only after the timeout without progress', () {
      var now = DateTime.utc(2026, 12, 1, 12);
      final watchdog = StallWatchdog(
        timeout: const Duration(seconds: 120),
        clock: () => now,
      );

      expect(watchdog.stalled, isFalse);
      watchdog.reset();
      now = now.add(const Duration(seconds: 100));
      expect(watchdog.stalled, isFalse);
      now = now.add(const Duration(seconds: 20));
      expect(watchdog.stalled, isTrue);

      watchdog.reset();
      expect(watchdog.stalled, isFalse);
      watchdog.clear();
      expect(watchdog.stalled, isFalse);
    });
  });
}
