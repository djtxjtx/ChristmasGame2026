/// 확인 창 (legacy confirm()) + **글자 입력 확인**(학생 계정 삭제처럼 되돌릴 수 없는 일: 이름을 직접 입력해야 버튼이 켜짐).
library;

import 'package:material_ui/material_ui.dart';

/// [typeToConfirm] 이 있으면 그 글자를 그대로 입력해야 [confirmLabel] 버튼이 눌린다.
Future<bool> confirmDialog(
  BuildContext context, {
  String title = '확인',
  required String message,
  String confirmLabel = '확인',
  String cancelLabel = '취소',
  bool danger = false,
  String? typeToConfirm,
}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) =>
        _ConfirmDialog(title: title, message: message, confirmLabel: confirmLabel, cancelLabel: cancelLabel, danger: danger, typeToConfirm: typeToConfirm),
  );
  return r == true;
}

class _ConfirmDialog extends StatefulWidget {
  final String title, message, confirmLabel, cancelLabel;
  final bool danger;
  final String? typeToConfirm;
  const _ConfirmDialog({
    required this.title,
    required this.message,
    required this.confirmLabel,
    required this.cancelLabel,
    required this.danger,
    this.typeToConfirm,
  });

  @override
  State<_ConfirmDialog> createState() => _ConfirmDialogState();
}

class _ConfirmDialogState extends State<_ConfirmDialog> {
  final _ctl = TextEditingController();

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  bool get _ok => widget.typeToConfirm == null || _ctl.text.trim() == widget.typeToConfirm;

  @override
  Widget build(BuildContext context) {
    final t = widget.typeToConfirm;
    return AlertDialog(
      title: Text(widget.title),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.message),
            if (t != null) ...[
              const SizedBox(height: 14),
              Text('확인을 위해 「$t」 을(를) 그대로 입력하세요.', style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              TextField(
                key: const Key('confirm-type-field'),
                controller: _ctl,
                autofocus: true,
                decoration: InputDecoration(border: const OutlineInputBorder(), hintText: t),
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) {
                  if (_ok) Navigator.pop(context, true);
                },
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(widget.cancelLabel)),
        FilledButton(
          key: const Key('confirm-ok'),
          style: widget.danger ? FilledButton.styleFrom(backgroundColor: Colors.red.shade700) : null,
          onPressed: _ok ? () => Navigator.pop(context, true) : null,
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
