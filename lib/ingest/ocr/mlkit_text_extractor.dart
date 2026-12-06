import 'dart:io';
import 'dart:ui' as ui;

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:pdfrx/pdfrx.dart';

import 'reading_order.dart';
import 'text_extractor.dart';

/// On-device [TextExtractor]: ML Kit for images, pdfrx for PDFs (with an
/// ML Kit fallback for scanned PDFs that carry no text layer).
///
/// Nothing leaves the device and no intermediate file survives: the PNGs
/// rendered for the PDF fallback are deleted in `finally`. Deleting the
/// shared file itself is the caller's job (see `lib/ingest/share`).
///
/// pdfrx needs `pdfrxFlutterInitialize()`; it is idempotent and is called
/// lazily before opening a PDF, so calling it in `main()` is optional.
class DeviceTextExtractor implements TextExtractor {
  DeviceTextExtractor({
    this.minPdfTextChars = 20,
    this.fallbackPages = 2,
    this.fallbackScale = 2.0,
  });

  /// Below this many non-blank chars the PDF is treated as scanned.
  final int minPdfTextChars;

  /// How many leading pages are rendered and OCR'd in the fallback.
  final int fallbackPages;

  /// Render scale relative to 72 dpi (2.0 ≈ 144 dpi).
  final double fallbackScale;

  static const _imageExtensions = {
    'png',
    'jpg',
    'jpeg',
    'webp',
    'heic',
    'heif',
    'bmp',
    'gif',
  };

  @override
  Future<String> extractText(File file, {String? mimeType}) async {
    final mime = mimeType?.toLowerCase().trim();
    final ext = _extensionOf(file.path);
    if (mime == 'application/pdf' || ext == 'pdf') {
      return _extractFromPdf(file);
    }
    if ((mime?.startsWith('image/') ?? false) ||
        _imageExtensions.contains(ext)) {
      return _recognizeImages([file.path]);
    }
    throw UnsupportedError(
      'Tipo de archivo no soportado: ${mimeType ?? (ext.isEmpty ? '?' : ext)}',
    );
  }

  Future<String> _extractFromPdf(File file) async {
    await pdfrxFlutterInitialize();
    final doc = await PdfDocument.openFile(file.path);
    try {
      final buffer = StringBuffer();
      for (final page in doc.pages) {
        final text = await page.loadStructuredText();
        final pageText = text.fullText.trim();
        if (pageText.isEmpty) continue;
        if (buffer.isNotEmpty) buffer.write('\n');
        buffer.write(pageText);
      }
      final extracted = buffer.toString();
      if (_nonBlankLength(extracted) >= minPdfTextChars) return extracted;
      final ocr = await _ocrPdfPages(doc, file.parent);
      return _nonBlankLength(ocr) > _nonBlankLength(extracted)
          ? ocr
          : extracted;
    } finally {
      await doc.dispose();
    }
  }

  /// Renders the first [fallbackPages] pages to temporary PNGs next to the
  /// shared file, OCRs them and deletes them.
  Future<String> _ocrPdfPages(PdfDocument doc, Directory tempDir) async {
    final rendered = <File>[];
    try {
      final stamp = DateTime.now().microsecondsSinceEpoch;
      final pages = doc.pages.take(fallbackPages).toList();
      for (var i = 0; i < pages.length; i++) {
        final png = await _renderPagePng(pages[i]);
        if (png == null) continue;
        final out = File('${tempDir.path}/ocr_${stamp}_$i.png');
        rendered.add(out);
        await out.writeAsBytes(png, flush: true);
      }
      if (rendered.isEmpty) return '';
      return await _recognizeImages([for (final f in rendered) f.path]);
    } finally {
      for (final f in rendered) {
        try {
          if (await f.exists()) await f.delete();
        } catch (_) {
          // Best effort: it lives in the cache dir anyway.
        }
      }
    }
  }

  Future<List<int>?> _renderPagePng(PdfPage page) async {
    final w = page.width * fallbackScale;
    final h = page.height * fallbackScale;
    final pdfImage = await page.render(
      fullWidth: w,
      fullHeight: h,
      backgroundColor: 0xffffffff,
    );
    if (pdfImage == null) return null;
    ui.Image? image;
    try {
      image = await pdfImage.createImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      return bytes?.buffer.asUint8List();
    } finally {
      image?.dispose();
      pdfImage.dispose();
    }
  }

  Future<String> _recognizeImages(List<String> paths) async {
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final pages = <String>[];
      for (final path in paths) {
        final result = await recognizer.processImage(
          InputImage.fromFilePath(path),
        );
        final lines = [
          for (final block in result.blocks)
            for (final line in block.lines)
              OcrLine(
                text: line.text,
                left: line.boundingBox.left,
                top: line.boundingBox.top,
                right: line.boundingBox.right,
                bottom: line.boundingBox.bottom,
              ),
        ];
        final text = joinLinesInReadingOrder(lines);
        if (text.isNotEmpty) pages.add(text);
      }
      return pages.join('\n');
    } finally {
      await recognizer.close();
    }
  }

  static String _extensionOf(String path) {
    final name = path.split(RegExp(r'[/\\]')).last;
    final dot = name.lastIndexOf('.');
    return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  }

  static int _nonBlankLength(String s) =>
      s.replaceAll(RegExp(r'\s'), '').length;
}
