import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_handler/share_handler.dart';

import '../ocr/text_extractor.dart';
import '../parsers/parsed_transaction.dart';

/// Name of the app-owned subdirectory (inside the cache) where receipts are
/// copied while being processed. Always emptied afterwards.
const receiptCacheDirName = 'receipts';

/// Resolves the app cache root. Injectable so tests don't need path_provider.
typedef CacheDirResolver = Future<Directory> Function();

int _lastReceiptId = 0;

/// A file shared to the app (image or PDF), ready to be processed.
///
/// Each share gets its own [id]: share_handler reuses the original file name,
/// so two receipts named `comprobante.pdf` share a path but are different.
@immutable
class SharedReceipt {
  SharedReceipt({required this.path, this.mimeType, int? id})
    : id = id ?? _nextReceiptId();

  final int id;
  final String path;
  final String? mimeType;

  bool get isPdf => mimeType == 'application/pdf';

  static int _nextReceiptId() {
    final now = DateTime.now().microsecondsSinceEpoch;
    _lastReceiptId = now > _lastReceiptId ? now : _lastReceiptId + 1;
    return _lastReceiptId;
  }

  @override
  bool operator ==(Object other) => other is SharedReceipt && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'SharedReceipt($mimeType)';
}

const _mimeByExtension = <String, String>{
  'pdf': 'application/pdf',
  'png': 'image/png',
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'webp': 'image/webp',
  'heic': 'image/heic',
  'heif': 'image/heif',
  'gif': 'image/gif',
  'bmp': 'image/bmp',
};

String _extensionOf(String path) {
  final name = _basename(path);
  final dot = name.lastIndexOf('.');
  return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
}

String _basename(String path) {
  final normalized = path.replaceAll('\\', '/');
  final slash = normalized.lastIndexOf('/');
  return slash < 0 ? normalized : normalized.substring(slash + 1);
}

/// Converts a share_handler attachment into a [SharedReceipt], or null when
/// it is not an image or a PDF.
SharedReceipt? receiptFromAttachment(SharedAttachment? attachment) {
  if (attachment == null || attachment.path.isEmpty) return null;
  final mime = _mimeByExtension[_extensionOf(attachment.path)];
  if (mime != null) return SharedReceipt(path: attachment.path, mimeType: mime);
  if (attachment.type == SharedAttachmentType.image) {
    // Image without a known extension: let the extractor sniff it.
    return SharedReceipt(path: attachment.path, mimeType: 'image/*');
  }
  if (attachment.type == SharedAttachmentType.file &&
      _extensionOf(attachment.path).isEmpty) {
    // The manifest only accepts image/* and application/pdf, so a non-image
    // file without extension is a PDF. Processing it also deletes the copy.
    return SharedReceipt(path: attachment.path, mimeType: 'application/pdf');
  }
  return null;
}

/// All valid receipts inside a share (text-only shares yield nothing).
List<SharedReceipt> receiptsFromMedia(SharedMedia media) => [
  for (final a in media.attachments ?? const <SharedAttachment?>[])
    ?receiptFromAttachment(a),
];

/// Listens to Android share intents (cold start + while running) and exposes
/// them as a single [Stream] of receipts.
///
/// Events emitted before anyone listens are buffered and flushed to the first
/// listener, so the cold-start share is never lost.
class ShareIntake {
  ShareIntake({ShareHandlerPlatform? handler})
    : _handler = handler ?? ShareHandler.instance {
    _controller = StreamController<SharedReceipt>.broadcast(
      onListen: _flushPending,
    );
  }

  final ShareHandlerPlatform _handler;
  late final StreamController<SharedReceipt> _controller;
  final List<SharedReceipt> _pending = [];
  StreamSubscription<SharedMedia>? _subscription;
  bool _started = false;

  /// Receipts shared to the app. Already filtered to images and PDFs.
  Stream<SharedReceipt> get receipts => _controller.stream;

  /// Starts listening. Idempotent; safe to call on every app start.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    _subscription = _handler.sharedMediaStream.listen(
      _onMedia,
      onError: (Object e, StackTrace s) =>
          debugPrint('ShareIntake: stream error ${e.runtimeType}'),
    );
    try {
      final initial = await _handler.getInitialSharedMedia();
      if (initial != null) {
        // Clear it natively so a hot restart / re-attach doesn't replay it.
        await _handler.resetInitialSharedMedia();
        _onMedia(initial);
      }
    } catch (e) {
      debugPrint('ShareIntake: initial media error ${e.runtimeType}');
    }
  }

  /// One share = one receipt: with several files (SEND_MULTIPLE) only the
  /// first is used. The rest are still deleted so nothing stays in cache.
  void _onMedia(SharedMedia media) {
    final receipts = receiptsFromMedia(media);
    if (receipts.isEmpty) return;
    for (final extra in receipts.skip(1)) {
      unawaited(_deleteIfCached(extra.path));
    }
    final receipt = receipts.first;
    if (_controller.hasListener) {
      _controller.add(receipt);
    } else {
      _pending.add(receipt);
    }
  }

  Future<void> _deleteIfCached(String path) async {
    try {
      final cache = await getTemporaryDirectory();
      if (_isInside(path, cache.path)) await _deleteQuietly(File(path));
    } catch (_) {
      // purgeReceiptCache() cleans it on next start.
    }
  }

  void _flushPending() {
    if (_pending.isEmpty) return;
    final items = List<SharedReceipt>.of(_pending);
    _pending.clear();
    // Defer so the new listener is fully attached before receiving events.
    scheduleMicrotask(() => items.forEach(_controller.add));
  }

  Future<void> dispose() async {
    await _subscription?.cancel();
    await _controller.close();
  }
}

/// Turns a [SharedReceipt] into a [ParsedTransaction]. Never throws and never
/// leaves the receipt on disk.
class ReceiptProcessor {
  ReceiptProcessor({
    required this._extractor,
    required this._parsers,
    CacheDirResolver? cacheDir,
  }) : _cacheDir = cacheDir ?? getTemporaryDirectory;

  final TextExtractor _extractor;
  final List<TransactionParser> _parsers;
  final CacheDirResolver _cacheDir;

  Future<ParsedTransaction> process(SharedReceipt receipt) async {
    File? copy;
    Directory? cacheRoot;
    final original = File(receipt.path);
    String text;
    try {
      cacheRoot = await _cacheDir();
      final dir = Directory(
        '${cacheRoot.path}${Platform.pathSeparator}$receiptCacheDirName',
      );
      await dir.create(recursive: true);
      copy = File(
        '${dir.path}${Platform.pathSeparator}'
        '${DateTime.now().microsecondsSinceEpoch}_${_basename(receipt.path)}',
      );
      await original.copy(copy.path);
      text = await _extractor.extractText(copy, mimeType: receipt.mimeType);
    } catch (e) {
      // Never break the flow: the form opens empty instead.
      debugPrint('ReceiptProcessor: extraction failed (${e.runtimeType})');
      return const ParsedTransaction(rawText: '');
    } finally {
      await _deleteQuietly(copy);
      if (cacheRoot != null && _isInside(original.path, cacheRoot.path)) {
        // share_handler copies content:// URIs into the cache: remove it.
        await _deleteQuietly(original);
      }
    }

    for (final parser in _parsers) {
      try {
        if (parser.canParse(text)) return parser.parse(text);
      } catch (e) {
        debugPrint('ReceiptProcessor: parser failed (${e.runtimeType})');
        return ParsedTransaction(rawText: text);
      }
    }
    return ParsedTransaction(rawText: text);
  }
}

bool _isInside(String path, String dir) {
  String norm(String p) =>
      File(p).absolute.path
          .replaceAll('\\', '/')
          .replaceAll(RegExp(r'/+$'), '');
  final d = norm(dir);
  return norm(path).startsWith('$d/');
}

Future<void> _deleteQuietly(File? file) async {
  if (file == null) return;
  try {
    if (await file.exists()) await file.delete();
  } catch (_) {
    // Best effort; purgeReceiptCache() cleans leftovers on next start.
  }
}

/// Deletes leftovers from a previous crash: files in `receipts/` and any
/// image/PDF that share_handler copied to the cache root.
///
/// Files younger than [minAge] are kept: on a cold start share_handler has
/// already copied the incoming file before Dart runs, and another engine of
/// the same app may be processing a receipt right now. The [ReceiptProcessor]
/// deletes those itself.
Future<void> purgeReceiptCache({
  CacheDirResolver? cacheDir,
  Duration minAge = const Duration(minutes: 10),
  DateTime? now,
}) async {
  try {
    final root = await (cacheDir ?? getTemporaryDirectory)();
    final receipts = Directory(
      '${root.path}${Platform.pathSeparator}$receiptCacheDirName',
    );
    final cutoff = (now ?? DateTime.now()).subtract(minAge);
    if (await receipts.exists()) {
      await for (final entity in receipts.list(followLinks: false)) {
        if (entity is File && (await entity.lastModified()).isBefore(cutoff)) {
          await _deleteQuietly(entity);
        }
      }
    }
    await for (final entity in root.list(followLinks: false)) {
      if (entity is File &&
          _mimeByExtension.containsKey(_extensionOf(entity.path)) &&
          (await entity.lastModified()).isBefore(cutoff)) {
        await _deleteQuietly(entity);
      }
    }
  } catch (e) {
    debugPrint('purgeReceiptCache: ${e.runtimeType}');
  }
}
