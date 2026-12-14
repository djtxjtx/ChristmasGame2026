/// 서버 상태 창 (legacy app/main.py run_gui — tkinter 런처를 대신함).
///
/// 포트 · [서버 시작]/[서버 중지] · 학생 접속 주소 · 검색된 IPv4 · 실시간 상태(접속 휴대폰·마지막 요청·서버 IP)
/// · 경고(IP 변경·배터리·태그 재기록) · 알림(자동 재시작) · [관리자 화면] [랭킹 대형 화면] [연결 테스트 페이지] [데이터 폴더]
/// [방화벽 안내] · 자동 실행 체크 · 절전 방지 · 10분 자동 백업 상태 · 안내문.
library;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/providers.dart';
import '../util/files.dart';
import '../util/ko_format.dart';
import '../widgets/panel.dart';
import '../widgets/toast.dart';

class ServerStatusScreen extends ConsumerStatefulWidget {
  /// [관리자 화면 열기] 를 누르면 부른다(root 에서 관리자 탭으로 이동)
  final VoidCallback? onOpenAdmin;
  const ServerStatusScreen({super.key, this.onOpenAdmin});
  @override
  ConsumerState<ServerStatusScreen> createState() => _ServerStatusScreenState();
}

class _ServerStatusScreenState extends ConsumerState<ServerStatusScreen> {
  late final TextEditingController _port;

  @override
  void initState() {
    super.initState();
    _port = TextEditingController(text: '${ref.read(serverControllerProvider).port}');
  }

  @override
  void dispose() {
    _port.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final p = int.tryParse(_port.text.trim());
    final ctl = ref.read(serverControllerProvider.notifier);
    if (p == null || p < 1 || p > 65535) {
      await showErrorDialog(context, '포트 번호가 올바르지 않습니다.', title: '오류');
      return;
    }
    final ok = await ctl.start(p);
    if (!ok && mounted) await showErrorDialog(context, ref.read(serverControllerProvider).error ?? '실패', title: '서버 시작 실패');
  }

  Future<void> _firewallGuide() => showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('방화벽 · 공유기 안내'),
      content: const SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Windows', style: TextStyle(fontWeight: FontWeight.bold)),
              Text('• 처음 서버를 시작할 때 "Windows 보안 경고(방화벽)" 창이 뜨면 [개인 네트워크]에 체크하고 [액세스 허용]을 누르세요.'),
              Text('• 창을 놓쳤다면: 제어판 > Windows Defender 방화벽 > 고급 설정 > 인바운드 규칙 > 새 규칙 > 포트 > TCP, 이 프로그램의 포트(기본 8080) > 연결 허용 > 개인.'),
              SizedBox(height: 10),
              Text('macOS', style: TextStyle(fontWeight: FontWeight.bold)),
              Text('• "들어오는 네트워크 연결을 허용하시겠습니까?" 창이 뜨면 [허용]을 누르세요.'),
              Text('• 시스템 설정 > 네트워크 > 방화벽 > 옵션에서 이 앱이 "들어오는 연결 허용"인지 확인하세요.'),
              SizedBox(height: 10),
              Text('공유기', style: TextStyle(fontWeight: FontWeight.bold)),
              Text("• 공유기의 'AP 격리/클라이언트 격리' 기능이 켜져 있으면 학생 폰이 접속하지 못합니다."),
              Text('• 서버 컴퓨터 IP가 바뀌면 NFC 태그 URL도 바뀝니다. 공유기에서 DHCP 예약(고정 IP)을 권장합니다.'),
              Text('• 외부 인터넷 공개·포트포워딩은 하지 마세요.'),
              SizedBox(height: 10),
              Text('확인 방법: 학생 휴대폰으로 [연결 테스트 페이지] 주소(…/net-test)를 열어 보세요.'),
            ],
          ),
        ),
      ),
      actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('닫기'))],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(serverControllerProvider);
    final info = ref.read(engineInfoProvider);
    final power = ref.read(powerProvider);
    final st = s.status;
    final ips = st?.lanIps ?? info.lanIps;
    final port = s.port;
    final warnings = s.warnings;
    return ListView(
      key: const Key('server-status'),
      padding: const EdgeInsets.all(20),
      children: [
        Text('크리스마스 미션 게임 서버', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 2),
        const Text('학생 스마트폰과 이 컴퓨터가 같은 학원 Wi-Fi(공유기)에 연결되어 있어야 합니다.'),
        const SizedBox(height: 14),
        RowWrap(
          children: [
            const Text('포트:'),
            SizedBox(
              width: 100,
              child: TextField(
                key: const Key('port-field'),
                controller: _port,
                enabled: !s.running && !s.busy,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
              ),
            ),
            FilledButton(key: const Key('server-start'), onPressed: s.running || s.busy ? null : _start, child: const Text('서버 시작')),
            OutlinedButton(
              key: const Key('server-stop'),
              onPressed: !s.running || s.busy ? null : () => ref.read(serverControllerProvider.notifier).stop(),
              child: const Text('서버 중지'),
            ),
            if (s.busy) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          s.running ? '● 서버 실행 중 — 관리자 화면에서 행사를 관리하세요.' : '서버가 꺼져 있습니다.',
          key: const Key('server-state-text'),
          style: TextStyle(color: s.running ? const Color(0xFF00AA55) : Colors.grey.shade700, fontWeight: FontWeight.bold, fontSize: 15),
        ),
        if (s.error != null) Padding(padding: const EdgeInsets.only(top: 6), child: Note.text(s.error!, red: true)),
        const SizedBox(height: 10),
        const Text('학생 접속 주소 (NFC 태그 URL의 앞부분):'),
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  border: Border.all(color: Theme.of(context).dividerColor),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: SelectableText(
                  s.running ? s.baseUrl : '',
                  key: const Key('student-url'),
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 16),
                ),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: !s.running
                  ? null
                  : () {
                      Clipboard.setData(ClipboardData(text: s.baseUrl));
                      showToast('복사했습니다: ${s.baseUrl}');
                    },
              child: const Text('복사'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text('검색된 이 컴퓨터의 내부망 IPv4: ${ips.isEmpty ? '없음 (Wi-Fi/랜 연결 확인)' : ips.join(', ')}'),
        const SizedBox(height: 8),
        if (s.running && st != null) Text('📱 접속 중인 휴대폰 ${st.phonesOnline}대 · 마지막 학생 요청 ${st.lastRequest} · 서버 IP ${st.serverIp}', key: const Key('live-line')),
        if (s.running && warnings.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              warnings.join('\n'),
              key: const Key('warn-line'),
              style: TextStyle(color: Colors.red.shade700, fontWeight: FontWeight.bold, fontSize: 15),
            ),
          ),
        if (s.restartMsg.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              s.restartMsg,
              key: const Key('info-line'),
              style: const TextStyle(color: Color(0xFF0066CC)),
            ),
          ),
        const SizedBox(height: 14),
        RowWrap(
          children: [
            FilledButton.tonal(key: const Key('open-admin'), onPressed: s.running ? widget.onOpenAdmin : null, child: const Text('관리자 화면 열기')),
            OutlinedButton(onPressed: s.running ? () => openInBrowser('http://localhost:$port/board') : null, child: const Text('랭킹 대형 화면')),
            OutlinedButton(onPressed: s.running ? () => openInBrowser('http://localhost:$port/net-test') : null, child: const Text('연결 테스트 페이지')),
            OutlinedButton(onPressed: () => openFolder(info.dataDir), child: const Text('데이터 폴더')),
            OutlinedButton(onPressed: _firewallGuide, child: const Text('방화벽 안내')),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Checkbox(
              key: const Key('autostart-check'),
              value: s.autostart,
              onChanged: !power.autostartSupported
                  ? null
                  : (v) async {
                      final err = await ref.read(serverControllerProvider.notifier).setAutostart(v ?? false);
                      if (err != null && context.mounted) await showErrorDialog(context, err, title: '자동 실행');
                    },
            ),
            Flexible(
              child: Text(
                power.autostartSupported
                    ? 'Windows 시작 시 이 프로그램 자동 실행 (기본 꺼짐)'
                    : '컴퓨터 시작 시 자동 실행: 이 운영체제에서는 아직 지원하지 않습니다 (macOS: 시스템 설정 > 일반 > 로그인 항목에 이 앱을 추가하세요)',
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text('🔋 ${power.describe(s.sleepPrevented)}', key: const Key('sleep-line')),
        Text(
          '💾 자동 백업: 서버가 켜져 있는 동안 10분마다 (backups/auto, 최근 24개)'
          '${st?.lastBackupAt != null ? ' · 마지막 ${hhmmss(st!.lastBackupAt)}' : ''}',
          key: const Key('backup-line'),
        ),
        const SizedBox(height: 14),
        Text(
          "※ 처음 시작할 때 방화벽 창이 뜨면 '개인 네트워크' 허용을 눌러 주세요.\n"
          "※ 공유기의 'AP 격리/클라이언트 격리' 기능이 켜져 있으면 학생 폰이 접속하지 못합니다.\n"
          '※ 서버 컴퓨터 IP가 바뀌면 NFC 태그 URL도 바뀝니다. 공유기에서 DHCP 예약(고정 IP)을 권장합니다.\n'
          '※ 데이터 폴더(학생 기록·협찬 로고 보관): ${info.dataDir}\n'
          '※ 프로그램 폴더(게임·초기 구성·웹 화면): ${info.programDir}${info.gamesDirExists ? '' : '  ⚠ games 폴더 없음'}',
          style: TextStyle(color: Colors.grey.shade700),
        ),
      ],
    );
  }
}
