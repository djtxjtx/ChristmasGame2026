/// PDF 인쇄 (v4.0) — 예전 `/admin/print/*` HTML 인쇄 페이지를 대신하는 기본 인쇄 경로.
///
/// 화면에서 쓰는 법 (한 줄):
/// ```dart
/// await printPdf(context, ref, (ps) => ps.loginCards(ids: [3, 5]));   // 미리보기 창 → [인쇄] / [PDF로 저장]
/// ```
/// - [PrintService] 의 메서드 하나 = 인쇄물 하나. 내장 서버 관리자 API(`GET /api/admin/print_data/<종류>`, 127.0.0.1)에서
///   인쇄 시점의 최신 데이터(협찬 print_card 슬롯·행사 정보 포함)를 받아 PDF 를 만든다. 결과는 [PrintJob](PDF 바이트·용지·파일 이름).
/// - 미리보기·인쇄·저장 UI 는 `print_preview.dart` 의 [printPdf] / [showPrintPreview].
/// - QR 은 `qr` 패키지로 PDF 안에 **벡터**로 그린다(로고 없음). 글꼴은 Pretendard 서브셋 CGKorean(+ CGKoreanExt 대체)을 PDF 에 넣는다.
/// - 서버 HTML 인쇄 페이지(`openPrintPage`)는 그대로 남아 있다(원격 관리·예비 경로).
library;

import 'dart:typed_data';

import 'package:pdf/pdf.dart';

import '../api/api_client.dart';
import 'pdf_assets.dart';
import 'pdf_layouts.dart';

export 'pdf_layouts.dart' show TagCardStyle, TagKindFilter;
export 'print_preview.dart' show printPdf, printPdfWith, showPrintPreview, savePdfFile;

/// 만든 PDF 하나.
class PrintJob {
  /// 미리보기 창 제목 (예: '로그인 카드')
  final String title;

  /// 저장 창 기본 파일 이름 (예: '로그인카드_20261224.pdf')
  final String fileName;
  final Uint8List bytes;

  /// 기본 용지 (A4 또는 A5)
  final PdfPageFormat format;

  /// 페이지 수
  final int pages;

  /// 인쇄물에 담긴 항목 수 (카드 장수·학생 수 등, 안내 문구용)
  final int count;

  const PrintJob({
    required this.title,
    required this.fileName,
    required this.bytes,
    required this.format,
    required this.pages,
    required this.count,
  });
}

/// 인쇄 데이터를 받지 못했을 때 (서버 오류 문구 그대로).
class PrintException implements Exception {
  final String message;
  const PrintException(this.message);
  @override
  String toString() => message;
}

/// 인쇄물 만들기. [api] 는 앱의 관리자 클라이언트(`apiClientProvider`).
class PrintService {
  final ApiClient api;

  /// 글꼴. 생략하면 앱 asset(`assets/fonts/print/`)에서 한 번 읽어 재사용한다.
  final PdfAssets? assets;

  PrintService(this.api, {this.assets});

  Future<PdfAssets> _assets() async => assets ?? await PdfAssets.load();

  Future<Map<String, Object?>> _data(String kind, [Map<String, String> args = const {}]) async {
    final q = args.isEmpty ? '' : '?${Uri(queryParameters: args).query}';
    final r = await api.get('/api/admin/print_data/$kind$q');
    if (!r.ok) throw PrintException(r.errorText);
    return r.data;
  }

  /// 데이터 안의 그림 주소(협찬 로고·주최 로고)를 미리 받아 둔다. 실패한 그림은 빠진다.
  Future<Map<String, Uint8List>> _images(Map<String, Object?> data) async {
    final out = <String, Uint8List>{};
    for (final url in collectImageUrls(data)) {
      final d = await api.download(url);
      if (d.ok && d.bytes.isNotEmpty) out[url] = d.bytes;
    }
    return out;
  }

  Future<PrintJob> _build(String kind, Map<String, String> args, PdfBuilder builder) async {
    final data = await _data(kind, args);
    final images = await _images(data);
    return builder(PdfInput(data: data, images: images, assets: await _assets()));
  }

  // ------------------------------------------------------------------ 인쇄물

  /// NFC 태그 안내 카드 (A4, 2열 카드 또는 크게 1열). legacy `/admin/print/tags`.
  /// [codes] 를 주면 그 태그만(비활성 포함), 없으면 활성 태그 전부. [kind]: 보물만 / 보물 제외.
  Future<PrintJob> tagCards({List<String>? codes, TagCardStyle style = TagCardStyle.card, TagKindFilter kind = TagKindFilter.all}) =>
      _build('tags', {
        if (codes != null && codes.isNotEmpty) 'codes': codes.join(','),
        if (kind != TagKindFilter.all) 'kind': kind.name,
      }, (i) => buildTagCards(i, style: style, title: kind == TagKindFilter.treasure ? '숨은 보물 태그 카드' : 'NFC 태그 안내 카드'));

  /// 회원가입(JOIN) 안내 카드 — Wi-Fi QR(관리자 인쇄물 전용) + 가입 QR. 크게 1장.
  Future<PrintJob> joinCard() => _build('tags', {'codes': 'JOIN'}, (i) => buildTagCards(i, style: TagCardStyle.large, title: '회원가입 안내 카드'));

  /// 숨은 보물 태그 목록·카드 (보물 태그만, 기본 NFC 전용 — 보물별 'QR 포함'일 때만 QR).
  Future<PrintJob> treasureList({TagCardStyle style = TagCardStyle.card}) => tagCards(kind: TagKindFilter.treasure, style: style);

  /// 학생 로그인 카드 (A4 한 장에 8명: 이름·학년·비밀번호·로그인 QR·Wi-Fi QR). **서버 컴퓨터(localhost)에서만** — 앱은 localhost.
  /// [ids] 학생 id 목록, 또는 [all] = 사용 중인 학생 전부(학년·이름순). 토큰이 없던 학생은 이때 발급된다(legacy 와 같음).
  Future<PrintJob> loginCards({List<int>? ids, bool all = false}) =>
      _build('login_cards', {'ids': all ? 'all' : (ids ?? const []).join(',')}, buildLoginCards);

  /// 입장 안내 포스터 (A4): ① Wi-Fi QR ② 게임 시작 QR(현장 가입 켜짐) 또는 로그인 카드 안내 ③ 연결 유지. Wi-Fi 이름이 없으면 [PrintException].
  Future<PrintJob> entrancePoster() => _build('poster', const {}, buildEntrancePoster);

  /// 시상 명단 (A4, 학년대별 1~3위). 확정 전이면 경고 줄.
  Future<PrintJob> awardsList() => _build('awards', const {}, buildAwardsList);

  /// 미션 완주 인증서 (A5, 학생 1명 = 1장). 대상: [ids] → [names] → [band](학년대 key, 'all' = 전체) 순. [doneOnly] = 완료 미션 1개 이상.
  Future<PrintJob> certificates({List<int>? ids, List<String>? names, String? band, bool doneOnly = false}) => _build('certificates', {
        if (ids != null && ids.isNotEmpty) 'ids': ids.join(','),
        if (names != null && names.isNotEmpty) 'names': names.join(','),
        if (band != null && band.isNotEmpty) 'band': band,
        if (doneOnly) 'done_only': '1',
      }, buildCertificates);

  /// 태그 기록 순서표 (A4 표: 순번·확인칸·코드·이름·QR·기록할 URL·설치 장소) + [withStickers] 이면 뒤에 번호 스티커. 작업용(학생 배포 금지).
  Future<PrintJob> tagOrderSheet({bool withStickers = true}) =>
      _build('tag_order', const {}, (i) => buildTagOrderSheet(i, withStickers: withStickers));

  /// 번호 스티커만 (A4, 5열, 태그 코드 크게).
  Future<PrintJob> numberStickers() => _build('tag_order', const {}, buildNumberStickers);

  /// 미수령 선물 목록 (A4 표: 학생·학년·선물·수량·수령 번호·확인칸).
  Future<PrintJob> unpickedList() => _build('unpicked', const {}, buildUnpickedList);
}
