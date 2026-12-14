/// 이모지 그림 고르기 (v4.0) — 학생 웹과 **같은 이모지 아틀라스**(apps/student_web/assets/emoji/emoji_atlas.webp + emoji_index.json,
/// Twemoji CC BY 4.0)를 그대로 읽어 쓴다. 파일을 복사해 두지 않는다.
///
/// 찾는 순서 (먼저 있는 곳):
///   1. 학생 웹 빌드 폴더(`EngineInfo.webDir`, 설치본의 `program/web`) 의 `assets/assets/emoji/`
///   2. 프로그램 폴더·현재 폴더·실행 파일 폴더에서 위로 올라가며 `apps/student_web/assets/emoji/` (개발 실행)
///   3. 자기 서버에서 받기 `/assets/assets/emoji/…` (학생 웹이 켜져 있을 때)
///
/// 게임 아이콘 값은 이모지 글자 그대로(`games.icon_emoji`) 저장한다 → 학생 웹이 자기 아틀라스로 그린다.
/// 아틀라스에 없는 글자거나 그림을 아직 못 읽었으면 글자(Text)로 그린다.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../state/providers.dart';

class EmojiIndex {
  final int cell;
  final int cols;
  final Map<String, int> items;
  final List<String> picker;
  final String attribution;
  final Uint8List? imageBytes;
  final String source;
  const EmojiIndex({
    required this.cell,
    required this.cols,
    required this.items,
    required this.picker,
    this.attribution = '',
    this.imageBytes,
    this.source = '',
  });

  static EmojiIndex? parse(String json, Uint8List? image, String source) {
    try {
      final idx = (jsonDecode(json) as Map).cast<String, Object?>();
      final items = (idx['items'] as Map).map((k, v) => MapEntry('$k', (v as num).toInt()));
      final picker = [for (final e in (idx['picker'] as List? ?? items.keys.toList())) '$e'];
      return EmojiIndex(
        cell: (idx['cell'] as num).toInt(),
        cols: (idx['cols'] as num).toInt(),
        items: items,
        picker: picker,
        attribution: '${idx['attribution'] ?? ''}',
        imageBytes: image,
        source: source,
      );
    } catch (_) {
      return null;
    }
  }

  /// 학생 웹 EmojiAtlas.indexOf 와 같은 규칙 (U+FE0F 무시)
  int? indexOf(String emoji) => items[String.fromCharCodes(emoji.trim().runes.where((c) => c != 0xFE0F))];
}

/// 아틀라스 폴더 후보 (테스트에서 확인할 수 있게 공개)
List<String> emojiDirCandidates({String? webDir, String? programDir, String? cwd, String? exe}) {
  final out = <String>[];
  if (webDir != null && webDir.isNotEmpty) out.add(p.join(webDir, 'assets', 'assets', 'emoji'));
  if (programDir != null && programDir.isNotEmpty) out.add(p.join(programDir, 'web', 'assets', 'assets', 'emoji'));
  for (final start in [programDir, cwd ?? Directory.current.path, p.dirname(exe ?? Platform.resolvedExecutable)]) {
    if (start == null || start.isEmpty) continue;
    var d = p.absolute(start);
    for (var i = 0; i < 12; i++) {
      out.add(p.join(d, 'apps', 'student_web', 'assets', 'emoji'));
      out.add(p.join(d, 'christmas_game', 'apps', 'student_web', 'assets', 'emoji'));
      final parent = p.dirname(d);
      if (parent == d) break;
      d = parent;
    }
  }
  return out;
}

EmojiIndex? loadEmojiIndexFromDirs(List<String> dirs) {
  for (final d in dirs) {
    final f = File(p.join(d, 'emoji_index.json'));
    if (!f.existsSync()) continue;
    try {
      final json = f.readAsStringSync();
      final name = (jsonDecode(json) as Map)['image'] as String? ?? 'emoji_atlas.webp';
      final img = File(p.join(d, name));
      final idx = EmojiIndex.parse(json, img.existsSync() ? img.readAsBytesSync() : null, d);
      if (idx != null) return idx;
    } catch (_) {}
  }
  return null;
}

/// 이모지 목록(+그림 파일 바이트). 파일에서 못 찾으면 자기 서버에서 받는다.
final emojiIndexProvider = FutureProvider<EmojiIndex?>((ref) async {
  String? webDir, programDir;
  try {
    final info = ref.read(engineInfoProvider);
    webDir = info.webDir;
    programDir = info.programDir;
  } catch (_) {}
  final local = loadEmojiIndexFromDirs(emojiDirCandidates(webDir: webDir, programDir: programDir));
  if (local != null) return local;
  final api = ref.read(apiClientProvider);
  final j = await api.download('/assets/assets/emoji/emoji_index.json');
  if (!j.ok) return null;
  final text = utf8.decode(j.bytes, allowMalformed: true);
  String name = 'emoji_atlas.webp';
  try {
    name = (jsonDecode(text) as Map)['image'] as String? ?? name;
  } catch (_) {
    return null;
  }
  final im = await api.download('/assets/assets/emoji/$name');
  return EmojiIndex.parse(text, im.ok ? im.bytes : null, 'server');
});

/// 아틀라스 그림 (디코딩). 실패하면 null → 글자로 그린다.
final emojiAtlasImageProvider = FutureProvider<ui.Image?>((ref) async {
  final idx = await ref.watch(emojiIndexProvider.future);
  final bytes = idx?.imageBytes;
  if (bytes == null) return null;
  try {
    final codec = await ui.instantiateImageCodec(bytes);
    return (await codec.getNextFrame()).image;
  } catch (_) {
    return null;
  }
});

/// 이모지 하나를 아틀라스 그림으로 그린다 (없으면 글자).
class AtlasEmoji extends ConsumerWidget {
  final String emoji;
  final double size;
  const AtlasEmoji(this.emoji, {super.key, this.size = 28});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final idx = ref.watch(emojiIndexProvider).value;
    final img = ref.watch(emojiAtlasImageProvider).value;
    final i = idx?.indexOf(emoji);
    if (idx == null || img == null || i == null) {
      return SizedBox(
        width: size,
        height: size,
        child: Center(
          child: Text(emoji, style: TextStyle(fontSize: size * 0.78, height: 1)),
        ),
      );
    }
    return CustomPaint(size: Size.square(size), painter: _CellPainter(img, idx.cell, idx.cols, i));
  }
}

class _CellPainter extends CustomPainter {
  final ui.Image image;
  final int cell, cols, index;
  _CellPainter(this.image, this.cell, this.cols, this.index);

  @override
  void paint(Canvas canvas, Size size) {
    final src = Rect.fromLTWH(((index % cols) * cell).toDouble(), ((index ~/ cols) * cell).toDouble(), cell.toDouble(), cell.toDouble());
    canvas.drawImageRect(image, src, Offset.zero & size, Paint()..filterQuality = FilterQuality.medium);
  }

  @override
  bool shouldRepaint(_CellPainter old) => old.image != image || old.index != index;
}

/// 이모지 고르기 창. 고른 이모지(글자) 또는 null(취소).
Future<String?> showEmojiPicker(BuildContext context, {String? current, String title = '아이콘 고르기'}) {
  return showDialog<String>(
    context: context,
    builder: (c) => _EmojiPickerDialog(current: current, title: title),
  );
}

class _EmojiPickerDialog extends ConsumerWidget {
  final String? current;
  final String title;
  const _EmojiPickerDialog({this.current, required this.title});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final idx = ref.watch(emojiIndexProvider);
    return AlertDialog(
      key: const Key('emoji-picker'),
      title: Text(title),
      content: SizedBox(
        width: 620,
        height: 420,
        child: idx.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Text('이모지 그림을 불러오지 못했습니다: $e'),
          data: (d) {
            if (d == null) return const Text('이모지 그림 파일(학생 웹 emoji_atlas)을 찾지 못했습니다.');
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('학생 휴대폰 화면과 같은 그림으로 보입니다.', style: TextStyle(fontSize: 12.5)),
                const SizedBox(height: 6),
                Expanded(
                  child: GridView.extent(
                    maxCrossAxisExtent: 52,
                    mainAxisSpacing: 4,
                    crossAxisSpacing: 4,
                    children: [
                      for (final e in d.picker)
                        Tooltip(
                          message: e,
                          child: InkWell(
                            key: Key('emoji-$e'),
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => Navigator.pop(context, e),
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: e == current ? Theme.of(context).colorScheme.primary : Colors.transparent, width: 2),
                              ),
                              alignment: Alignment.center,
                              child: AtlasEmoji(e, size: 34),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (d.attribution.isNotEmpty) Text(d.attribution, style: TextStyle(fontSize: 11, color: Theme.of(context).hintColor)),
              ],
            );
          },
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소'))],
    );
  }
}

/// [이모지 고르기] 버튼 + 지금 고른 이모지 그림
class EmojiPickButton extends StatelessWidget {
  final String value;
  final ValueChanged<String> onChanged;
  final String label;
  final double size;
  final Key? buttonKey;
  const EmojiPickButton({super.key, required this.value, required this.onChanged, this.label = '고르기', this.size = 30, this.buttonKey});

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: size + 8,
        height: size + 8,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          border: Border.all(color: Theme.of(context).dividerColor),
          borderRadius: BorderRadius.circular(6),
        ),
        child: value.isEmpty ? const SizedBox.shrink() : AtlasEmoji(value, size: size),
      ),
      const SizedBox(width: 4),
      OutlinedButton(
        key: buttonKey,
        onPressed: () async {
          final e = await showEmojiPicker(context, current: value);
          if (e != null) onChanged(e);
        },
        child: Text(label),
      ),
    ],
  );
}
