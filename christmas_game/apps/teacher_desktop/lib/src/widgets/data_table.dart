/// 관리자 표 (legacy `<table>` + `.tbl-wrap`). 칸 값은 String·num·Widget·null 을 받는다(null → '-').
/// 글자는 항상 일반 텍스트(Text)로만 그린다 — 사용자 입력을 해석하지 않는다(CLAUDE.md 9).
library;

import 'package:material_ui/material_ui.dart';

class CgTable extends StatelessWidget {
  final List<String> columns;
  final List<List<Object?>> rows;

  /// 오른쪽 정렬할 열 번호 (숫자 열)
  final Set<int> numeric;
  final String emptyText;

  /// 행마다 Key (테스트·드래그용, 선택)
  final List<Key?>? rowKeys;
  final double minColumnWidth;

  const CgTable({
    super.key,
    required this.columns,
    required this.rows,
    this.numeric = const {},
    this.emptyText = '자료가 없습니다.',
    this.rowKeys,
    this.minColumnWidth = 60,
  });

  Widget _cell(BuildContext context, Object? v, int col, {bool header = false}) {
    final align = numeric.contains(col) ? Alignment.centerRight : Alignment.centerLeft;
    Widget child;
    if (v is Widget) {
      child = v;
    } else {
      child = Text(v == null ? '-' : '$v', style: header ? const TextStyle(fontWeight: FontWeight.bold) : null, softWrap: true);
    }
    return Container(
      alignment: align,
      constraints: BoxConstraints(minWidth: minColumnWidth),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final border = BorderSide(color: Theme.of(context).dividerColor);
    final head = TableRow(
      decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest),
      children: [for (var i = 0; i < columns.length; i++) _cell(context, columns[i], i, header: true)],
    );
    final body = <TableRow>[
      for (var r = 0; r < rows.length; r++)
        TableRow(
          key: rowKeys != null && r < rowKeys!.length ? rowKeys![r] as LocalKey? : null,
          children: [for (var i = 0; i < columns.length; i++) _cell(context, i < rows[r].length ? rows[r][i] : null, i)],
        ),
    ];
    return LayoutBuilder(
      builder: (context, c) {
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: c.maxWidth.isFinite ? c.maxWidth : 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Table(
                  defaultColumnWidth: const IntrinsicColumnWidth(),
                  defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                  border: TableBorder(horizontalInside: border, bottom: border, top: border),
                  children: [head, ...body],
                ),
                if (rows.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(10),
                    child: Text(emptyText, style: TextStyle(color: Theme.of(context).hintColor)),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
