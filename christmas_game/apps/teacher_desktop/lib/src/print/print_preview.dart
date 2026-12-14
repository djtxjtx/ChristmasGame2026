/// PDF 미리보기·인쇄·저장 창.
///
/// ```dart
/// await printPdf(context, ref, (ps) => ps.awardsList());          // ref = WidgetRef (ConsumerState 의 ref)
/// ```
/// 1) "인쇄물을 만드는 중…" 표시 → 2) 미리보기 창(`PdfPreview`): [인쇄](운영체제 인쇄 창, `Printing.layoutPdf`) · [PDF로 저장](저장 창).
/// 데이터를 받지 못하면 오류 창(서버 문구 그대로).
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:printing/printing.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../state/providers.dart';
import '../widgets/toast.dart';
import 'print_service.dart';

const pdfType = XTypeGroup(label: 'PDF', extensions: ['pdf'], uniformTypeIdentifiers: ['com.adobe.pdf'], mimeTypes: ['application/pdf']);

/// 인쇄물 만들기 → 미리보기 창. 만든 [PrintJob] (실패·취소면 null).
Future<PrintJob?> printPdf(BuildContext context, WidgetRef ref, Future<PrintJob> Function(PrintService ps) build) =>
    printPdfWith(context, ref.read(apiClientProvider), build);

/// [printPdf] 와 같음 — [ApiClient] 를 직접 줄 때.
Future<PrintJob?> printPdfWith(BuildContext context, ApiClient api, Future<PrintJob> Function(PrintService ps) build) async {
  final nav = Navigator.of(context, rootNavigator: true);
  var open = true;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const AlertDialog(
      content: Row(children: [
        SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
        SizedBox(width: 16),
        Text('인쇄물을 만드는 중…'),
      ]),
    ),
  ).whenComplete(() => open = false);
  PrintJob? job;
  String? error;
  try {
    job = await build(PrintService(api));
  } on PrintException catch (e) {
    error = e.message;
  } catch (e) {
    error = '인쇄물을 만들지 못했습니다: $e';
  }
  if (open) nav.pop();
  if (!context.mounted) return job;
  if (error != null) {
    await showErrorDialog(context, error, title: '인쇄');
    return null;
  }
  await showPrintPreview(context, job!);
  return job;
}

/// 미리보기 창 (인쇄 · PDF로 저장).
Future<void> showPrintPreview(BuildContext context, PrintJob job) {
  return showDialog<void>(
    context: context,
    builder: (c) => Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: SizedBox(
        width: 900,
        height: 1000,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
            child: Row(children: [
              Expanded(
                child: Text('${job.title} · ${job.pages}쪽 · ${_paper(job)}',
                    style: Theme.of(c).textTheme.titleMedium, overflow: TextOverflow.ellipsis),
              ),
              TextButton.icon(
                onPressed: () => savePdfFile(job),
                icon: const Icon(Icons.save_alt),
                label: const Text('PDF로 저장'),
              ),
              const SizedBox(width: 4),
              FilledButton.icon(
                onPressed: () => Printing.layoutPdf(onLayout: (_) async => job.bytes, name: job.fileName, format: job.format),
                icon: const Icon(Icons.print),
                label: const Text('인쇄'),
              ),
              IconButton(tooltip: '닫기', onPressed: () => Navigator.pop(c), icon: const Icon(Icons.close)),
            ]),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('협찬·홍보·행사 정보는 지금 저장된 설정으로 채웠습니다. 인쇄할 때 용지 크기와 "실제 크기(100%)"를 확인하세요.',
                  style: TextStyle(fontSize: 12, color: Colors.black54)),
            ),
          ),
          const Divider(height: 12),
          Expanded(
            child: PdfPreview(
              build: (_) async => job.bytes,
              initialPageFormat: job.format,
              pdfFileName: job.fileName,
              useActions: false, // 인쇄·저장 버튼은 위 줄에
              canChangePageFormat: false,
              canChangeOrientation: false,
              canDebug: false,
              maxPageWidth: 760,
            ),
          ),
        ]),
      ),
    ),
  );
}

String _paper(PrintJob j) => (j.format.width - PdfPageFormatA5.width).abs() < 1 ? 'A5' : 'A4';

/// 저장 창 → PDF 파일 쓰기. 저장한 경로(취소면 null).
Future<String?> savePdfFile(PrintJob job) async {
  final loc = await getSaveLocation(suggestedName: job.fileName, acceptedTypeGroups: const [pdfType]);
  if (loc == null) return null;
  var path = loc.path;
  if (!path.toLowerCase().endsWith('.pdf')) path = '$path.pdf';
  await File(path).writeAsBytes(Uint8List.fromList(job.bytes), flush: true);
  showToast('저장했습니다: $path');
  return path;
}

/// A5 폭 (pt) — 용지 이름 표시용.
abstract final class PdfPageFormatA5 {
  static const double width = 148 * 72 / 25.4;
}
