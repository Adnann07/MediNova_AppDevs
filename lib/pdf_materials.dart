import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:pdfx/pdfx.dart' as pdfx;
import 'package:syncfusion_flutter_pdf/pdf.dart';
import 'package:tesseract_ocr/ocr_engine_config.dart';
import 'package:tesseract_ocr/tesseract_ocr.dart';

class PdfMaterial {
  const PdfMaterial(this.name, this.bytes);

  final String name;
  final List<int> bytes;

  int get size => bytes.length;
}

Future<List<PdfMaterial>> pickPdfMaterials() async {
  final selection = await FilePicker.platform.pickFiles(
    type: FileType.custom,
    allowedExtensions: const ['pdf'],
    allowMultiple: true,
    withData: true,
  );
  if (selection == null) return const [];
  final files = selection.files;
  if (files.length > 3) {
    throw Exception('Choose no more than three PDFs at a time.');
  }
  if (files.any((file) => file.size > 15 * 1024 * 1024)) {
    throw Exception('Each PDF must be 15 MB or smaller.');
  }
  if (files.fold<int>(0, (total, file) => total + file.size) >
      25 * 1024 * 1024) {
    throw Exception('The combined PDF size must be 25 MB or smaller.');
  }
  return files.map((file) {
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      throw Exception('Could not read ${file.name}. Select the file again.');
    }
    return PdfMaterial(file.name, bytes);
  }).toList();
}

Future<List<Map<String, dynamic>>> extractPdfPages(
  List<PdfMaterial> files, {
  void Function(String message)? onProgress,
}) async {
  final pages = <Map<String, dynamic>>[];
  var totalPages = 0;
  for (final file in files) {
    final document = PdfDocument(inputBytes: file.bytes);
    try {
      if (document.pages.count > 40 || totalPages + document.pages.count > 80) {
        throw Exception(
          'Each PDF may contain up to 40 pages, with 80 pages combined.',
        );
      }
      totalPages += document.pages.count;
      for (var index = 0; index < document.pages.count; index += 1) {
        onProgress?.call(
          'Reading ${file.name}, page ${index + 1} of ${document.pages.count}…',
        );
        var text = PdfTextExtractor(document)
            .extractText(startPageIndex: index, endPageIndex: index)
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        if (text.length < 40) {
          onProgress?.call(
            'Running on-device OCR · ${file.name}, page ${index + 1}…',
          );
          final ocrText = await _recognizePage(file, index + 1);
          if (ocrText.length > text.length) text = ocrText;
        }
        if (text.length >= 20) {
          pages.add({
            'documentName': file.name,
            'pageNumber': index + 1,
            'text': text.length > 10000 ? text.substring(0, 10000) : text,
          });
        }
      }
    } finally {
      document.dispose();
    }
  }
  if (pages.isEmpty) {
    throw Exception('No readable text was found. Try a clearer PDF.');
  }
  return pages;
}

Future<String> _recognizePage(PdfMaterial file, int pageNumber) async {
  final document = await pdfx.PdfDocument.openData(
    Uint8List.fromList(file.bytes),
  );
  try {
    final page = await document.getPage(pageNumber);
    try {
      final scale = min(1.7, 1400 / page.width);
      final image = await page.render(
        width: page.width * scale,
        height: page.height * scale,
        format: pdfx.PdfPageImageFormat.jpeg,
        quality: 90,
      );
      if (image == null) {
        throw Exception(
          'Could not render ${file.name}, page $pageNumber for OCR.',
        );
      }
      final path =
          '${Directory.systemTemp.path}${Platform.pathSeparator}'
          'medinova-ocr-${DateTime.now().microsecondsSinceEpoch}.jpg';
      final imageFile = File(path);
      try {
        await imageFile.writeAsBytes(image.bytes, flush: true);
        final recognized = await TesseractOcr.extractText(
          path,
          config: const OCRConfig(language: 'eng', engine: OCREngine.tesseract),
        );
        return recognized.replaceAll(RegExp(r'\s+'), ' ').trim();
      } finally {
        if (await imageFile.exists()) await imageFile.delete();
      }
    } finally {
      await page.close();
    }
  } finally {
    await document.close();
  }
}
