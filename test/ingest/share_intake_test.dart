import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/ingest/ocr/text_extractor.dart';
import 'package:gastos/ingest/parsers/parsed_transaction.dart';
import 'package:gastos/ingest/share/share_intake.dart';
import 'package:share_handler/share_handler.dart';

class _FakeExtractor implements TextExtractor {
  _FakeExtractor({this.text = '', this.error});

  final String text;
  final Object? error;
  final List<String> seenPaths = [];
  final List<String?> seenMimes = [];

  @override
  Future<String> extractText(File file, {String? mimeType}) async {
    seenPaths.add(file.path);
    seenMimes.add(mimeType);
    expect(file.existsSync(), isTrue, reason: 'copy must exist during OCR');
    if (error != null) throw error!;
    return text;
  }
}

class _FakeParser implements TransactionParser {
  _FakeParser(this.marker, this.result);

  final String marker;
  final ParsedTransaction result;
  int parseCalls = 0;

  @override
  bool canParse(String text) => text.contains(marker);

  @override
  ParsedTransaction parse(String text) {
    parseCalls++;
    return result;
  }
}

class _FakeShareHandler extends ShareHandlerPlatform {
  _FakeShareHandler(this.initial);

  SharedMedia? initial;
  final controller = StreamController<SharedMedia>.broadcast();
  int resets = 0;

  @override
  Future<SharedMedia?> getInitialSharedMedia() async => initial;

  @override
  Future<void> resetInitialSharedMedia() async {
    resets++;
    initial = null;
  }

  @override
  Stream<SharedMedia> get sharedMediaStream => controller.stream;
}

void main() {
  late Directory cacheRoot;

  setUp(() async {
    cacheRoot = await Directory.systemTemp.createTemp('gastos_cache_');
  });

  tearDown(() async {
    if (await cacheRoot.exists()) await cacheRoot.delete(recursive: true);
  });

  Directory receiptsDir() =>
      Directory('${cacheRoot.path}${Platform.pathSeparator}receipts');

  List<FileSystemEntity> receiptsLeft() =>
      receiptsDir().existsSync() ? receiptsDir().listSync() : const [];

  File writeFile(Directory dir, String name) {
    final f = File('${dir.path}${Platform.pathSeparator}$name');
    f.writeAsBytesSync([1, 2, 3]);
    return f;
  }

  ReceiptProcessor processor(
    TextExtractor extractor, [
    List<TransactionParser> parsers = const [],
  ]) => ReceiptProcessor(
    extractor: extractor,
    parsers: parsers,
    cacheDir: () async => cacheRoot,
  );

  group('ReceiptProcessor', () {
    test('deletes the copy and the cached original on success', () async {
      final original = writeFile(cacheRoot, 'comprobante.png');
      final extractor = _FakeExtractor(text: 'hola');

      final result = await processor(extractor)
          .process(SharedReceipt(path: original.path, mimeType: 'image/png'));

      expect(result.rawText, 'hola');
      expect(extractor.seenPaths.single, isNot(original.path));
      expect(extractor.seenPaths.single, contains('receipts'));
      expect(extractor.seenMimes.single, 'image/png');
      expect(receiptsLeft(), isEmpty);
      expect(original.existsSync(), isFalse);
    });

    test('keeps an original that lives outside the app cache', () async {
      final outside = await Directory.systemTemp.createTemp('gastos_ext_');
      addTearDown(() => outside.delete(recursive: true));
      final original = writeFile(outside, 'foto.jpg');

      await processor(_FakeExtractor(text: 'x'))
          .process(SharedReceipt(path: original.path, mimeType: 'image/jpeg'));

      expect(original.existsSync(), isTrue);
      expect(receiptsLeft(), isEmpty);
    });

    test('extractor error: deletes files and returns empty result', () async {
      final original = writeFile(cacheRoot, 'comprobante.pdf');

      final result = await processor(_FakeExtractor(error: Exception('boom')))
          .process(
            SharedReceipt(path: original.path, mimeType: 'application/pdf'),
          );

      expect(result.rawText, '');
      expect(result.amountCents, isNull);
      expect(receiptsLeft(), isEmpty);
      expect(original.existsSync(), isFalse);
    });

    test('missing source file returns empty result', () async {
      final result = await processor(_FakeExtractor(text: 'x')).process(
        SharedReceipt(
          path: '${cacheRoot.path}/nope.png',
          mimeType: 'image/png',
        ),
      );
      expect(result.rawText, '');
    });

    test('uses the first parser that canParse', () async {
      final original = writeFile(cacheRoot, 'mp.png');
      final skip = _FakeParser(
        'NOPE',
        const ParsedTransaction(rawText: 'skip'),
      );
      final first = _FakeParser(
        'Mercado Pago',
        const ParsedTransaction(rawText: 'first', amountCents: 1234),
      );
      final second = _FakeParser(
        'Mercado',
        const ParsedTransaction(rawText: 'second'),
      );

      final result = await processor(
        _FakeExtractor(text: 'Comprobante Mercado Pago'),
        [skip, first, second],
      ).process(SharedReceipt(path: original.path, mimeType: 'image/png'));

      expect(result.rawText, 'first');
      expect(result.amountCents, 1234);
      expect(skip.parseCalls, 0);
      expect(second.parseCalls, 0);
      expect(receiptsLeft(), isEmpty);
    });

    test('no parser matches: returns raw text only', () async {
      final original = writeFile(cacheRoot, 'otro.png');
      final result = await processor(_FakeExtractor(text: 'texto'), [
        _FakeParser('MP', const ParsedTransaction(rawText: 'mp')),
      ]).process(SharedReceipt(path: original.path, mimeType: 'image/png'));

      expect(result.rawText, 'texto');
      expect(result.amountCents, isNull);
    });
  });

  group('receiptFromAttachment', () {
    test('accepts images and PDFs, rejects others', () {
      expect(
        receiptFromAttachment(
          SharedAttachment(path: '/c/a.PDF', type: SharedAttachmentType.file),
        )?.mimeType,
        'application/pdf',
      );
      expect(
        receiptFromAttachment(
          SharedAttachment(path: '/c/a.jpg', type: SharedAttachmentType.image),
        )?.mimeType,
        'image/jpeg',
      );
      expect(
        receiptFromAttachment(
          SharedAttachment(path: '/c/a', type: SharedAttachmentType.image),
        )?.mimeType,
        'image/*',
      );
      expect(
        receiptFromAttachment(
          SharedAttachment(path: '/c/a.mp4', type: SharedAttachmentType.video),
        ),
        isNull,
      );
      expect(
        receiptFromAttachment(
          SharedAttachment(path: '/c/a.txt', type: SharedAttachmentType.file),
        ),
        isNull,
      );
      // PDF shared without extension: still processed (and thus deleted).
      expect(
        receiptFromAttachment(
          SharedAttachment(path: '/c/a', type: SharedAttachmentType.file),
        )?.mimeType,
        'application/pdf',
      );
    });

    test('two shares with the same file name are different receipts', () {
      final a = SharedReceipt(path: '/c/comprobante.pdf');
      final b = SharedReceipt(path: '/c/comprobante.pdf');
      expect(a, isNot(b));
      expect(a.id, isNot(b.id));
    });
  });

  group('ShareIntake', () {
    test('delivers initial media once (buffered) and then stream', () async {
      final handler = _FakeShareHandler(
        SharedMedia(
          attachments: [
            SharedAttachment(
              path: '/c/a.png',
              type: SharedAttachmentType.image,
            ),
          ],
        ),
      );
      final intake = ShareIntake(handler: handler);
      await intake.start();
      await intake.start(); // idempotent
      expect(handler.resets, 1);

      final received = <SharedReceipt>[];
      final sub = intake.receipts.listen(received.add);
      await Future<void>.delayed(Duration.zero);

      handler.controller.add(
        SharedMedia(
          attachments: [
            SharedAttachment(path: '/c/b.pdf', type: SharedAttachmentType.file),
          ],
        ),
      );
      handler.controller.add(SharedMedia(content: 'solo texto'));
      await Future<void>.delayed(Duration.zero);

      expect(received.map((r) => r.path), ['/c/a.png', '/c/b.pdf']);
      await sub.cancel();
      await intake.dispose();
      await handler.controller.close();
    });
  });

  group('purgeReceiptCache', () {
    test('removes old receipts, keeps fresh ones being processed', () async {
      receiptsDir().createSync();
      final leftover = writeFile(
        receiptsDir(),
        'leftover.png',
      )..setLastModifiedSync(DateTime.now().subtract(const Duration(hours: 1)));
      final inProgress = writeFile(receiptsDir(), 'in_progress.png');
      final old = writeFile(
        cacheRoot,
        'old.pdf',
      )..setLastModifiedSync(DateTime.now().subtract(const Duration(hours: 1)));
      final fresh = writeFile(cacheRoot, 'fresh.png');
      final other = writeFile(
        cacheRoot,
        'other.bin',
      )..setLastModifiedSync(DateTime.now().subtract(const Duration(hours: 1)));

      await purgeReceiptCache(cacheDir: () async => cacheRoot);

      expect(leftover.existsSync(), isFalse);
      expect(inProgress.existsSync(), isTrue);
      expect(old.existsSync(), isFalse);
      expect(fresh.existsSync(), isTrue);
      expect(other.existsSync(), isTrue);
    });
  });
}
