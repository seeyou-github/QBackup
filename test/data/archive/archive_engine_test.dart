import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/archive/archive_engine.dart';
import 'package:qbackup/data/archive/archive_verify.dart';
import 'package:qbackup/data/archive/counting_streams.dart';
import 'package:qbackup/data/archive/zip_writer.dart';
import 'package:qbackup/domain/models/archive.dart';
import 'package:qbackup/domain/models/compress_config.dart';
import 'package:qbackup/domain/run/cancellation.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('archive_engine');
  });

  tearDown(() async {
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
  });

  Future<File> writeSource(String name, String content) async {
    final file = File('${root.path}/src/$name');
    await file.parent.create(recursive: true);
    await file.writeAsString(content);
    return file;
  }

  ZipEntryPlan planFor(File file, String entryName, {bool store = false}) =>
      ZipEntryPlan(
        srcPath: file.path,
        entryName: entryName,
        size: file.lengthSync(),
        modifiedAt: file.lastModifiedSync(),
        store: store,
      );

  group('CountingInputStream', () {
    test('reports net read progress and ignores rewind', () async {
      final file = await writeSource('count.txt', 'x' * 5000);
      final inner = InputFileStream(file.path);
      var total = 0;
      final counting = CountingInputStream(inner, onBytes: (n) => total += n);

      final buffer = Uint8List(1024);
      counting.readInto(buffer, 0, 1024);
      expect(total, 1024);

      // 回退读位置不应重复计数。
      counting.rewind(512);
      counting.readInto(buffer, 0, 512);
      expect(total, 1024);

      counting.readInto(buffer, 0, 1024);
      expect(total, 2048);
      counting.closeSync();
    });
  });

  group('ZipWriter', () {
    test('writes entries and reports byte-accurate progress', () async {
      final a = await writeSource('a.txt', 'a' * 4000);
      final b = await writeSource('dir/b.txt', 'b' * 6000);
      final entries = [planFor(a, 'root/a.txt'), planFor(b, 'root/dir/b.txt')];
      final output = '${root.path}/out/root.zip';

      final events = <ArchiveProgress>[];
      final outcome = await ZipWriter(onProgress: events.add).write(
        ZipRequest(
          entries: entries,
          outputPath: output,
          level: CompressionLevel.normal,
        ),
      );

      expect(outcome.entryCount, 2);
      expect(outcome.bytes, greaterThan(0));
      expect(outcome.sha256, isNotNull);
      expect(File(output).existsSync(), isTrue);
      // 原子重命名：不留 .partial。
      expect(File('$output.partial').existsSync(), isFalse);

      // 进度单调不减，且最终读完所有输入字节。
      var last = -1;
      for (final event in events) {
        expect(event.overallBytes, greaterThanOrEqualTo(last));
        last = event.overallBytes;
      }
      expect(events.first.phase, ArchivePhase.compress);
      expect(events.last.phase, ArchivePhase.done);
      expect(events.last.fraction, 1);
      expect(
        events.map((e) => e.overallBytes).reduce((x, y) => x > y ? x : y),
        lessThanOrEqualTo(10000),
      );
      expect(events.any((e) => e.entryName == 'root/a.txt'), isTrue);
    });

    test('store level keeps already-compressed entries as-is', () async {
      final data = List<int>.generate(8192, (i) => i % 251);
      final file = File('${root.path}/src/blob.bin');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(data);

      final output = '${root.path}/out/store.zip';
      final outcome = await ZipWriter(onProgress: (_) {}).write(
        ZipRequest(
          entries: [planFor(file, 'blob.bin', store: true)],
          outputPath: output,
          level: CompressionLevel.normal,
        ),
      );

      expect(outcome.storedEntries, 1);
      final entry = (await listZip(output)).single;
      expect(entry.compressedSize, entry.size);
    });

    test('normal level shrinks repetitive text', () async {
      final file = await writeSource('repeat.txt', 'hello world\n' * 4000);
      final output = '${root.path}/out/normal.zip';
      await ZipWriter(onProgress: (_) {}).write(
        ZipRequest(
          entries: [planFor(file, 'repeat.txt')],
          outputPath: output,
          level: CompressionLevel.normal,
        ),
      );

      final entry = (await listZip(output)).single;
      expect(entry.compressedSize, lessThan(entry.size ~/ 4));
    });

    test('cancellation deletes the partial file', () async {
      final file = await writeSource('big.txt', 'z' * 20000);
      final output = '${root.path}/out/cancel.zip';
      final cancel = CancellationToken()..cancel();

      await expectLater(
        ZipWriter(
          onProgress: (_) {},
          isCancelled: () => cancel.isCancelled,
        ).write(
          ZipRequest(entries: [planFor(file, 'big.txt')], outputPath: output),
        ),
        throwsA(
          isA<AppError>().having(
            (e) => e.category,
            'category',
            AppErrorCategory.cancelled,
          ),
        ),
      );

      expect(File('$output.partial').existsSync(), isFalse);
      expect(File(output).existsSync(), isFalse);
    });

    test('源文件读不了时错误里带上具体文件与原因', () async {
      // 被独占占用的文件在 OS 层就是「打开失败」，用「打开前被删掉」来复现
      // 同一条路径：报错必须说得出是哪个文件，否则用户无从下手。
      final file = await writeSource('busy.txt', 'locked');
      final plan = planFor(file, 'busy.txt');
      await file.delete();
      final output = '${root.path}/out/busy.zip';

      await expectLater(
        ZipWriter(onProgress: (_) {})
            .write(ZipRequest(entries: [plan], outputPath: output)),
        throwsA(
          isA<AppError>()
              .having((e) => e.code, 'code', 'archive.io')
              .having((e) => e.path, 'path', file.path)
              .having((e) => (e.message ?? '').isNotEmpty, 'message', isTrue),
        ),
      );
      expect(File('$output.partial').existsSync(), isFalse);
      expect(File(output).existsSync(), isFalse);
    });

    test('password protects entries with AES-256', () async {
      final file = await writeSource('secret.txt', 'top secret payload');
      final output = '${root.path}/out/secret.zip';
      await ZipWriter(onProgress: (_) {}).write(
        ZipRequest(
          entries: [planFor(file, 'secret.txt')],
          outputPath: output,
          password: 'p@ssw0rd',
        ),
      );

      // 正确口令可完整校验。
      await expectLater(verifyZip(output, password: 'p@ssw0rd'), completes);
      // 错误口令映射为 auth。
      await expectLater(
        verifyZip(output, password: 'wrong'),
        throwsA(
          isA<AppError>().having(
            (e) => e.category,
            'category',
            AppErrorCategory.auth,
          ),
        ),
      );
    });
  });

  group('verifyZip', () {
    test('detects corrupted payload as integrity error', () async {
      final file = await writeSource('payload.txt', 'a' * 50000);
      final output = '${root.path}/out/tamper.zip';
      await ZipWriter(onProgress: (_) {}).write(
        ZipRequest(
          entries: [planFor(file, 'payload.txt')],
          outputPath: output,
          level: CompressionLevel.store,
        ),
      );

      // 篡改一段内容字节（跳过 30 字节本地头），CRC 必然不符。
      final bytes = await File(output).readAsBytes();
      for (var i = 40; i < 120; i++) {
        bytes[i] = bytes[i] ^ 0xFF;
      }
      await File(output).writeAsBytes(bytes);

      await expectLater(
        verifyZip(output),
        throwsA(
          isA<AppError>().having(
            (e) => e.category,
            'category',
            AppErrorCategory.integrity,
          ),
        ),
      );
    });
  });

  group('DartArchiveEngine', () {
    test('inline run produces a verifiable archive', () async {
      final a = await writeSource('a.txt', 'alpha' * 1000);
      final b = await writeSource('b.txt', 'beta' * 1000);
      final engine = DartArchiveEngine(useIsolate: false);
      final output = '${root.path}/out/inline.zip';

      final progress = <ArchiveProgress>[];
      final outcome = await engine.run(
        ZipRequest(
          entries: [planFor(a, 'root/a.txt'), planFor(b, 'root/b.txt')],
          outputPath: output,
        ),
        onProgress: progress.add,
      );

      expect(outcome.entryCount, 2);
      expect(progress.last.phase, ArchivePhase.done);
      expect(await engine.test(output), isTrue);

      final entries = await engine.list(output);
      expect(entries.map((e) => e.name), ['root/a.txt', 'root/b.txt']);
    });

    test('createZip streams progress and completes', () async {
      final a = await writeSource('a.txt', 'a' * 3000);
      final engine = DartArchiveEngine(useIsolate: false);
      final output = '${root.path}/out/stream.zip';

      final events = await engine
          .createZip(
            ZipRequest(entries: [planFor(a, 'a.txt')], outputPath: output),
          )
          .toList();

      expect(events, isNotEmpty);
      expect(events.last.phase, ArchivePhase.done);
      expect(File(output).existsSync(), isTrue);
    });

    test('isolate run matches inline behaviour', () async {
      final file = await writeSource('iso.txt', 'isolate payload ' * 500);
      final engine = DartArchiveEngine();
      final output = '${root.path}/out/isolate.zip';

      final outcome = await engine.run(
        ZipRequest(
          entries: [planFor(file, 'root/iso.txt')],
          outputPath: output,
        ),
      );

      expect(outcome.entryCount, 1);
      expect(await engine.test(output), isTrue);
    });

    test('isolate 里失败也要带上源文件路径', () async {
      // 压缩默认在后台 isolate 里跑：错误对象得跨 isolate 传回来，
      // 路径丢了的话界面又只剩「读盘失败」。
      final file = await writeSource('iso-busy.txt', 'locked');
      final plan = planFor(file, 'iso-busy.txt');
      await file.delete();

      await expectLater(
        DartArchiveEngine().run(
          ZipRequest(
            entries: [plan],
            outputPath: '${root.path}/out/iso-busy.zip',
          ),
        ),
        throwsA(
          isA<AppError>()
              .having((e) => e.code, 'code', 'archive.io')
              .having((e) => e.path, 'path', file.path),
        ),
      );
    });

    test('test() returns false for a wrong password', () async {
      final file = await writeSource('p.txt', 'payload');
      final output = '${root.path}/out/pw.zip';
      final engine = DartArchiveEngine(useIsolate: false);
      await engine.run(
        ZipRequest(
          entries: [planFor(file, 'p.txt')],
          outputPath: output,
          password: 'right',
        ),
      );

      expect(await engine.test(output, password: 'right'), isTrue);
      expect(await engine.test(output, password: 'wrong'), isFalse);
    });

    test('extract restores content and rejects unsafe paths', () async {
      final file = await writeSource('doc.txt', 'restored content');
      final output = '${root.path}/out/extract.zip';
      final engine = DartArchiveEngine(useIsolate: false);
      await engine.run(
        ZipRequest(
          entries: [planFor(file, 'root/doc.txt')],
          outputPath: output,
        ),
      );

      final dest = '${root.path}/restored';
      await engine.extract(output, dest);
      final restored = File('$dest/root/doc.txt');
      expect(restored.existsSync(), isTrue);
      expect(await restored.readAsString(), 'restored content');
    });

    test('extract rejects entries that escape the destination', () async {
      final evil = '${root.path}/out/evil.zip';
      await Directory('${root.path}/out').create(recursive: true);
      final encoder = ZipEncoder();
      final archive = Archive()
        ..addFile(ArchiveFile.string('../escape.txt', 'pwned'));
      await File(evil).writeAsBytes(
        encoder.encodeBytes(archive, level: DeflateLevel.defaultCompression),
      );

      final engine = DartArchiveEngine(useIsolate: false);
      final dest = '${root.path}/sandbox';
      await expectLater(
        engine.extract(evil, dest),
        throwsA(
          isA<AppError>().having((e) => e.code, 'code', 'archive.unsafe_path'),
        ),
      );
      expect(File('${root.path}/escape.txt').existsSync(), isFalse);
    });
  });

  group('AES MAC', () {
    test('tampered ciphertext maps to integrity error', () async {
      final file = await writeSource('mac.txt', 'm' * 20000);
      final output = '${root.path}/out/mac.zip';
      await ZipWriter(onProgress: (_) {}).write(
        ZipRequest(
          entries: [planFor(file, 'mac.txt')],
          outputPath: output,
          level: CompressionLevel.store,
          password: 'secret',
        ),
      );

      // 破坏密文尾部（避开口令校验字节，否则会先被判成口令错误）。
      final bytes = await File(output).readAsBytes();
      final start = bytes.length - 3000;
      for (var i = start; i < start + 100; i++) {
        bytes[i] = bytes[i] ^ 0xFF;
      }
      await File(output).writeAsBytes(bytes);

      await expectLater(
        verifyZip(output, password: 'secret'),
        throwsA(
          isA<AppError>().having(
            (e) => e.category,
            'category',
            AppErrorCategory.integrity,
          ),
        ),
      );
    });
  });
}
