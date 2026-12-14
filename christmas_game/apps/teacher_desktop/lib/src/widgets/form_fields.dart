/// 입력칸 도우미 (legacy limited(): 글자 수 제한 + "남은 글자 n / max").
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class LimitedTextField extends StatefulWidget {
  final String label;
  final TextEditingController controller;
  final int maxLength;
  final bool multiline;
  final String? hint;
  final double? width;
  const LimitedTextField({super.key, required this.label, required this.controller, required this.maxLength, this.multiline = false, this.hint, this.width});

  @override
  State<LimitedTextField> createState() => _LimitedTextFieldState();
}

class _LimitedTextFieldState extends State<LimitedTextField> {
  @override
  Widget build(BuildContext context) {
    final left = widget.maxLength - widget.controller.text.length;
    final field = TextField(
      controller: widget.controller,
      maxLines: widget.multiline ? 4 : 1,
      inputFormatters: [LengthLimitingTextInputFormatter(widget.maxLength)],
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        labelText: widget.label,
        hintText: widget.hint,
        border: const OutlineInputBorder(),
        isDense: true,
        helperText: '남은 글자 $left / ${widget.maxLength}',
      ),
    );
    return widget.width == null ? field : SizedBox(width: widget.width, child: field);
  }
}

/// 숫자 입력칸 (작은 너비)
class NumberField extends StatelessWidget {
  final TextEditingController controller;
  final String? label;
  final double width;
  final Key? fieldKey;
  const NumberField({super.key, required this.controller, this.label, this.width = 90, this.fieldKey});

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: TextField(
      key: fieldKey,
      controller: controller,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9-]'))],
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), isDense: true),
    ),
  );
}
