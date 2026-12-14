/// 대시보드 (legacy admin.js dashboard() + admin_notice.js + admin_rank.js + admin_event.js + admin_treasure.js dashPanel
/// + admin_tagsetup.js dashWarn). 5초마다 /api/admin/dashboard.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../panels/announce_panel.dart';
import '../panels/event_panel.dart';
import '../panels/event_settings_panel.dart';
import '../panels/help_requests_panel.dart';
import '../panels/rank_bands_panel.dart';
import '../state/providers.dart';
import '../util/files.dart';
import '../util/ko_format.dart';
import '../widgets/data_table.dart';
import '../widgets/form_fields.dart';
import '../widgets/image_upload.dart';
import '../widgets/panel.dart';
import '../widgets/polling.dart';
import '../widgets/toast.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});
  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> with PollingMixin {
  Map<String, Object?>? _d;
  String? _error;
  final Map<Object?, TextEditingController> _limits = {};

  @override
  void initState() {
    super.initState();
    startPolling(const Duration(seconds: 5), load);
  }

  @override
  void dispose() {
    for (final c in _limits.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> load() async {
    final d = await ref.read(apiClientProvider).get('/api/admin/dashboard');
    if (!mounted) return;
    setState(() {
      if (d.ok) {
        _d = d.data;
        _error = null;
      } else {
        _error = d.errorText;
      }
    });
  }

  List<Map<String, Object?>> _list(String k) => [for (final x in (_d?[k] as List? ?? const [])) (x as Map).cast<String, Object?>()];

  @override
  Widget build(BuildContext context) {
    final port = ref.watch(serverControllerProvider.select((s) => s.port));
    final d = _d;
    return ListView(
      key: const Key('dashboard'),
      padding: const EdgeInsets.all(18),
      children: [
        const HelpRequestsPanel(),
        const ScreenTitle('NFC 행사 대시보드'),
        const AnnouncePanel(),
        if (_error != null) Note.text(_error!, red: true),
        if (d == null)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (d != null) ..._live(context, d, port),
        const RankBandsPanel(),
        const EventSettingsPanel(),
      ],
    );
  }

  List<Widget> _live(BuildContext context, Map<String, Object?> d, int port) {
    final games = _list('games');
    final tags = _list('tags');
    final treasures = _list('treasures');
    final promo = (d['promo'] as Map?)?.cast<String, Object?>() ?? const {};
    final tagSetup = (d['tag_setup'] as Map?)?.cast<String, Object?>();
    final rewrite = (tagSetup?['rewrite'] as num?) ?? 0;
    return [
      for (final n in _list('notices'))
        Note(
          red: true,
          child: Row(
            children: [
              const Text('⚠️ ', style: TextStyle(fontWeight: FontWeight.bold)),
              Expanded(child: Text('${n['text']}')),
              OutlinedButton(
                onPressed: () async {
                  await ref.read(apiClientProvider).post('/api/admin/notices/dismiss', {'id': n['id']});
                  await load();
                },
                child: const Text('확인함'),
              ),
            ],
          ),
        ),
      for (final w in _list('crowd_warnings')) Note.text('🔴 ${w['text']}', red: true), // 5분 넘게 붐빔
      if (rewrite > 0)
        Note(
          key: const Key('dash-tag-rewrite'),
          red: true,
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '🏷 태그 $rewrite개 재기록 필요 ',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const TextSpan(text: '— 서버 주소(IP·포트)가 태그에 기록된 주소와 다릅니다. NFC 태그 관리 > 휴대폰으로 태그 등록하기 > [재기록 필요만 보기].'),
              ],
            ),
          ),
        ),
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            Kpi(key: const Key('kpi-online'), value: '${d['online']}', label: '현재 스마트폰 접속(2분 내)'),
            Kpi(key: const Key('kpi-total-students'), value: '${d['total_students']}', label: '전체 가입 학생'),
            Kpi(value: '${d['mission_total']}', label: '활성 미션 수'),
            Kpi(value: '${d['completion_rate']}%', label: '전체 미션 완료율'),
            Kpi(value: '${d['all_complete_students']}', label: '전체 완료 학생'),
            Kpi(value: '${d['pending_orders']}', label: '승인 대기 교환'),
            if (d['unpicked_orders'] != null)
              Kpi(
                key: const Key('kpi-unpicked'),
                value: '${d['unpicked_orders']}',
                label: d['unpicked_alert'] == true ? '⚠️ 미수령 선물(행사 종료됨)' : '미수령 선물',
                alert: d['unpicked_alert'] == true,
              ),
            Kpi(value: '${d['mode_label']}', label: '운영 모드'),
          ],
        ),
      ),
      EventPanel(d: d, reload: load),
      if (treasures.isNotEmpty)
        Panel(
          key: const Key('treasure-dash'),
          title: '🎁 숨은 보물 발견 현황',
          children: [
            Muted('보물은 미션 수·완료율에 들어가지 않습니다. 보물 코인 랭킹 포함: ${d['treasure_in_ranking'] == true ? '켜짐' : '꺼짐'}'),
            CgTable(
              columns: const ['보물', '발견 인원', '선착순', '남은 자리', '보너스 코인'],
              numeric: const {1, 2, 3, 4},
              rows: [
                for (final t in treasures)
                  [
                    RowWrap(
                      children: [
                        Text('${t['emoji']} ${t['name']}'),
                        if (t['active'] != true) const StatusTag('사용 안 함', kind: StatusTagKind.off),
                      ],
                    ),
                    t['found'],
                    (t['first_come'] as num? ?? 0) > 0 ? '${t['first_come']}' : '제한 없음',
                    t['remaining'] ?? '-',
                    t['bonus_coins'],
                  ],
              ],
            ),
          ],
        ),
      Panel(
        children: [
          RowWrap(
            children: [FilledButton.tonal(onPressed: () => openInBrowser('http://localhost:$port/board'), child: const Text('교실 대형 화면 랭킹 열기'))],
          ),
        ],
      ),
      Panel(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AdminImage(api: ref.read(apiClientProvider), path: '/api/admin/teacher_qr.png'),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('📱 선생님 휴대폰 화면', style: TextStyle(fontWeight: FontWeight.bold)),
                    const Muted(
                      '이 QR을 선생님 휴대폰으로 찍고 관리자 비밀번호로 로그인하세요. 휴대폰에서 코인·별 지급, 두 학생 코인 대결을 할 수 있고, '
                      '현실 게임은 그 휴대폰으로 현실 게임 NFC 태그를 찍으면 바로 시작됩니다.',
                    ),
                    TextButton(onPressed: () => openInBrowser('http://localhost:$port/teacher'), child: const Text('/teacher 열기')),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      Panel(
        key: const Key('games-table'),
        title: '게임별 현황',
        children: [
          CgTable(
            columns: const ['게임', '혼잡도(3분 내)', '태그 접속', '방문 인원', '진행 중', '완료 인원', '평균 소요', '일시 중지', '동시 접속 제한(0=없음)'],
            numeric: const {2, 3, 4, 5, 6},
            emptyText: '게임이 없습니다.',
            rows: [for (final g in games) _gameRow(context, g)],
          ),
        ],
      ),
      Panel(
        title: 'NFC 태그별 접속 횟수',
        children: [
          const Muted('※ 접속 횟수는 태그 URL 접속 수입니다. URL은 복사·공유될 수 있어 실제 NFC 태그를 대었는지는 증명하지 못합니다(QR 접속과도 구분 불가).'),
          CgTable(
            columns: const ['코드', '이름', '접속', '마지막 접속', '상태'],
            numeric: const {2},
            emptyText: '태그가 없습니다.',
            rows: [
              for (final t in tags)
                [
                  t['code'],
                  t['name'],
                  t['access'],
                  fmtT(t['last'] as num?),
                  StatusTag(t['active'] == true ? '활성' : '비활성', kind: t['active'] == true ? StatusTagKind.on : StatusTagKind.off),
                ],
            ],
          ),
        ],
      ),
      Panel(
        title: '협찬·홍보 요약',
        children: [
          RowWrap(
            children: [
              Text.rich(
                TextSpan(
                  children: [
                    const TextSpan(text: '현재 노출 중인 협찬사 '),
                    TextSpan(
                      text: '${promo['active_sponsors'] ?? 0}',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    TextSpan(text: '곳 · 협찬사 없을 때 기본 표시: ${promo['default_mode'] ?? '-'}'),
                  ],
                ),
              ),
              if (promo['global_off'] == true) const StatusTag('전체 홍보 꺼짐', kind: StatusTagKind.off),
            ],
          ),
          for (final s in (promo['slots'] as List? ?? const []).cast<Map>())
            Text('• ${s['label']} — ${s['enabled'] == true ? '켜짐' : '꺼짐'}, 노출 협찬사 ${s['sponsors']}곳'),
        ],
      ),
    ];
  }

  List<Object?> _gameRow(BuildContext context, Map<String, Object?> g) {
    final crowd = (g['crowd'] as Map?)?.cast<String, Object?>();
    final lim = _limits.putIfAbsent(g['id'], () => TextEditingController(text: '${g['max_concurrent'] ?? 0}'));
    final paused = g['paused'] == true;
    String crowdText() {
      if (crowd == null) return '-';
      final busy = (crowd['busy_sec'] as num?) ?? 0;
      return '${crowd['emoji']} ${crowd['label']} · ${crowd['count']}명'
          '${(crowd['limit'] as num? ?? 0) > 0 ? ' / 제한 ${crowd['limit']}' : ''}'
          '${busy >= 60 ? ' (${busy ~/ 60}분째)' : ''}';
    }

    Future<void> update(Map<String, Object?> body, [String? okMsg]) async {
      final r = await ref.read(apiClientProvider).post('/api/admin/games/${g['id']}', body);
      if (context.mounted) await showResult(context, r, okMsg);
      await load();
    }

    return [
      RowWrap(
        children: [
          Text('${g['name']}'),
          if (g['active'] != true) const StatusTag('비활성', kind: StatusTagKind.off),
        ],
      ),
      crowdText(),
      g['tag_access'],
      g['visitors'],
      g['playing'],
      g['completed'],
      g['avg_sec'] != null ? '${g['avg_sec']}초' : '-',
      paused
          ? FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
              onPressed: () => update({'paused': false}),
              child: const Text('일시 중지됨 → 재개'),
            )
          : OutlinedButton(onPressed: () => update({'paused': true}), child: const Text('일시 중지')),
      RowWrap(
        children: [
          NumberField(controller: lim, width: 80),
          OutlinedButton(onPressed: () => update({'max_concurrent': int.tryParse(lim.text) ?? 0}, '동시 접속 제한을 저장했습니다.'), child: const Text('저장')),
        ],
      ),
    ];
  }
}
