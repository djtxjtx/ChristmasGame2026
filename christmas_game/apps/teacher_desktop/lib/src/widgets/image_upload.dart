/// 이미지 고르기·올리기 (legacy fileBtn + upload). PNG/JPG/WebP 만, 5MB 이하 (CLAUDE.md 9 — SVG 금지).
/// 최종 확인(실제 디코딩·화소 제한)은 서버가 한다. 여기서는 빠른 사전 확인만.
library;

import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import 'toast.dart';

const maxUploadBytes = 5 * 1024 * 1024;
const imageTypeGroup = XTypeGroup(
  label: '이미지 (PNG·JPG·WebP)',
  extensions: ['png', 'jpg', 'jpeg', 'webp'],
  mimeTypes: ['image/png', 'image/jpeg', 'image/webp'],
  uniformTypeIdentifiers: ['public.png', 'public.jpeg', 'org.webmproject.webp'],
);

String? imageContentType(String filename) {
  final n = filename.toLowerCase();
  if (n.endsWith('.png')) return 'image/png';
  if (n.endsWith('.jpg') || n.endsWith('.jpeg')) return 'image/jpeg';
  if (n.endsWith('.webp')) return 'image/webp';
  return null;
}

/// 파일 창에서 이미지 하나를 고른다. 취소·형식 오류·5MB 초과면 null (오류는 토스트).
Future<UploadFile?> pickImageFile({String field = 'file'}) async {
  final f = await openFile(acceptedTypeGroups: const [imageTypeGroup]);
  if (f == null) return null;
  final ct = imageContentType(f.name);
  if (ct == null) {
    showToast('PNG·JPG·WebP 이미지만 올릴 수 있습니다(SVG 불가).', error: true);
    return null;
  }
  final len = await f.length();
  if (len > maxUploadBytes) {
    showToast('5MB 이하 이미지만 올릴 수 있습니다.', error: true);
    return null;
  }
  final Uint8List bytes = await f.readAsBytes();
  return UploadFile(field: field, filename: f.name, bytes: bytes, contentType: ct);
}

/// [이미지 올리기] 버튼: 고르면 [api].upload([path]) 후 결과 표시, 성공 시 [onUploaded].
class ImageUploadButton extends StatefulWidget {
  final String label;
  final ApiClient api;
  final String path;
  final Map<String, String> fields;
  final VoidCallback? onUploaded;
  const ImageUploadButton({super.key, required this.label, required this.api, required this.path, this.fields = const {}, this.onUploaded});

  @override
  State<ImageUploadButton> createState() => _ImageUploadButtonState();
}

class _ImageUploadButtonState extends State<ImageUploadButton> {
  bool _busy = false;

  Future<void> _go() async {
    final f = await pickImageFile();
    if (f == null || !mounted) return;
    setState(() => _busy = true);
    final r = await widget.api.upload(widget.path, file: f, fields: widget.fields);
    if (!mounted) return;
    setState(() => _busy = false);
    if (await showResult(context, r, '올렸습니다.')) widget.onUploaded?.call();
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: _busy ? null : _go,
    icon: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.upload),
    label: Text(widget.label),
  );
}

/// 관리자 세션이 필요한 이미지(QR PNG 등)를 받아 보여 준다. (Image.network 는 세션 쿠키가 없어 401)
class AdminImage extends StatefulWidget {
  final ApiClient api;
  final String path;
  final double width, height;
  const AdminImage({super.key, required this.api, required this.path, this.width = 120, this.height = 120});

  @override
  State<AdminImage> createState() => _AdminImageState();
}

class _AdminImageState extends State<AdminImage> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(AdminImage old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) _load();
  }

  Future<void> _load() async {
    final d = await widget.api.download(widget.path);
    if (mounted && d.ok) setState(() => _bytes = d.bytes);
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: widget.width,
    height: widget.height,
    child: _bytes == null ? const Center(child: Icon(Icons.qr_code_2, size: 40, color: Colors.black26)) : Image.memory(_bytes!, fit: BoxFit.contain),
  );
}
