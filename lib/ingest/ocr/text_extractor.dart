import 'dart:io';

/// Extracts text from a shared receipt (image or PDF), fully on-device.
abstract interface class TextExtractor {
  /// [mimeType] may be null; implementations fall back to the file extension.
  Future<String> extractText(File file, {String? mimeType});
}
