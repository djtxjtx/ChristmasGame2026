/// 네트워크 설정 (legacy admin.js settings() 의 네트워크 부분: 서버 주소·학생 접속 URL, 학원 Wi-Fi 체크리스트,
/// 📶 Wi-Fi 연결 QR, 관리자 비밀번호·백업) + 원격 관리(선생님 휴대폰) 정책 안내.
/// 운영 모드·보상·혼잡도·단계·랭킹 학년대·도움말 번역은 [운영 설정] 등 다른 메뉴로 나눴다(SCREENS.md).
library;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../print/print_service.dart';
import '../state/providers.dart';
import '../util/files.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/form_fields.dart';
import '../widgets/image_upload.dart';
import '../widgets/panel.dart';
import '../widgets/toast.dart';

class NetworkSettingsScreen extends ConsumerStatefulWidget {
  const NetworkSettingsScreen({super.key});
  @override
  ConsumerState<NetworkSettingsScreen> createState() => _NetworkSettingsScreenState();
}

class _NetworkSettingsScreenState extends ConsumerState<NetworkSettingsScreen> {
  Map<String, Object?>? _s; // settings
  Map<String, Object?>? _n; // network
  String? _dataDir, _version;
  String _ipSel = '';
  final _ipManual = TextEditingController();
  final _port = TextEditingController();
  final _ssid = TextEditingController();
  final _wpw = TextEditingController();
  String _wsec = 'WPA';
  bool _whidden = false;
  final _oldPw = TextEditingController();
  final _newPw = TextEditingController();
  int _qrNonce = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_ipManual, _port, _ssid, _wpw, _oldPw, _newPw]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final api = ref.read(apiClientProvider);
    final s = await api.get('/api/admin/settings');
    final n = await api.get('/api/admin/network');
    if (!mounted || !s.ok || !n.ok) return;
    final st = (s['settings'] as Map).cast<String, Object?>();
    final cands = [for (final c in (n['candidates'] as List? ?? const [])) '$c'];
    final ov = '${n['override'] ?? ''}';
    setState(() {
      _s = st;
      _n = n.data;
      _dataDir = '${s['data_dir'] ?? ''}';
      _version = '${s['version'] ?? ''}';
      _ipSel = ov.isNotEmpty && cands.contains(ov) ? ov : '';
      _ipManual.text = ov.isNotEmpty && !cands.contains(ov) ? ov : '';
      _port.text = '${n['port']}';
      _ssid.text = '${st['wifi_ssid'] ?? ''}';
      _wpw.text = '${st['wifi_password'] ?? ''}';
      _wsec = const ['WPA', 'WEP', 'nopass'].contains(st['wifi_security']) ? st['wifi_security'] as String : 'WPA';
      _whidden = st['wifi_hidden'] == true;
      _qrNonce++;
    });
  }

  Future<void> _saveAddress() async {
    final ok = await confirmDialog(context, message: '서버 주소·포트가 바뀌면 NFC 태그에 기록된 URL 과 QR코드도 바뀝니다. 태그를 다시 기록하고 QR을 다시 인쇄해야 합니다. 저장할까요?');
    if (!ok || !mounted) return;
    final r = await ref.read(apiClientProvider).post('/api/admin/settings', {
      'host_ip_override': _ipManual.text.trim().isNotEmpty ? _ipManual.text.trim() : _ipSel,
      'port': int.tryParse(_port.text.trim()) ?? _port.text,
    });
    if (!mounted) return;
    if (await showResult(context, r)) await _load();
  }

  Future<void> _restartOnPort() async {
    final p = int.tryParse(_port.text.trim());
    if (p == null) return;
    final ok = await confirmDialog(context, message: '서버를 껐다가 포트 $p 로 다시 켭니다. 그동안(몇 초) 학생 휴대폰 접속이 끊깁니다. 계속할까요?', confirmLabel: '다시 시작');
    if (!ok) return;
    final ctl = ref.read(serverControllerProvider.notifier);
    await ctl.stop();
    final started = await ctl.start(p);
    if (!started) showToast(ref.read(serverControllerProvider).error ?? '서버를 시작하지 못했습니다.', error: true);
  }

  Future<void> _saveWifi() async {
    final r = await ref.read(apiClientProvider).post('/api/admin/settings', {
      'wifi_ssid': _ssid.text,
      'wifi_password': _wpw.text,
      'wifi_security': _wsec,
      'wifi_hidden': _whidden,
    });
    if (!mounted) return;
    if (await showResult(context, r)) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = _s, n = _n;
    if (s == null || n == null) return const Center(child: CircularProgressIndicator());
    final api = ref.read(apiClientProvider);
    final cands = [for (final c in (n['candidates'] as List? ?? const [])) '$c'];
    final baseUrl = '${n['base_url']}';
    final runningPort = ref.watch(serverControllerProvider.select((x) => x.port));
    final dataDir = ref.read(engineInfoProvider).dataDir;
    return ListView(
      key: const Key('network-settings'),
      padding: const EdgeInsets.all(18),
      children: [
        const ScreenTitle('네트워크 설정'),
        Panel(
          title: '서버 주소 · 학생 접속 URL',
          children: [
            RowWrap(
              children: [
                const Text('현재 학생 접속 기준 주소:'),
                SelectableText(
                  baseUrl,
                  key: const Key('net-base-url'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                OutlinedButton(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: baseUrl));
                    showToast('복사했습니다: $baseUrl');
                  },
                  child: const Text('복사'),
                ),
                Text('· 연결 테스트: $baseUrl/net-test'),
              ],
            ),
            const SizedBox(height: 4),
            Text('검색된 이 컴퓨터의 LAN IPv4: ${cands.isEmpty ? '없음' : cands.join(', ')}'),
            const SizedBox(height: 10),
            RowWrap(
              children: [
                const Text('사용할 IP'),
                DropdownButton<String>(
                  value: _ipSel,
                  items: [
                    DropdownMenuItem(value: '', child: Text('자동 (${cands.isNotEmpty ? cands.first : '검색 실패'})')),
                    for (final ip in cands) DropdownMenuItem(value: ip, child: Text(ip)),
                  ],
                  onChanged: (v) => setState(() => _ipSel = v ?? ''),
                ),
                SizedBox(
                  width: 200,
                  child: TextField(
                    controller: _ipManual,
                    decoration: const InputDecoration(labelText: '또는 직접 입력', hintText: '직접 입력(선택)', border: OutlineInputBorder(), isDense: true),
                  ),
                ),
                NumberField(controller: _port, label: '포트', width: 110, fieldKey: const Key('net-port')),
                FilledButton(onPressed: _saveAddress, child: const Text('저장')),
              ],
            ),
            const Muted('포트를 바꾸면 서버를 다시 시작해야 적용됩니다.'),
            if ('${n['port']}' != '$runningPort')
              Note(
                child: RowWrap(
                  children: [
                    Text('저장된 포트(${n['port']})와 지금 실행 중인 포트($runningPort)가 다릅니다.'),
                    OutlinedButton(onPressed: _restartOnPort, child: Text('포트 ${n['port']} 로 서버 다시 시작')),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            const Note(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('학원 Wi-Fi 체크리스트', style: TextStyle(fontWeight: FontWeight.bold)),
                  Text('• 서버 컴퓨터와 학생 스마트폰이 같은 공유기(Wi-Fi)에 연결되어야 합니다.'),
                  Text('• 공유기의 AP 격리(AP Isolation)·클라이언트 격리·게스트 네트워크 격리가 켜져 있으면 폰이 서버에 접속하지 못합니다. 끄거나 격리되지 않는 SSID를 쓰세요.'),
                  Text('• 서버 컴퓨터 IP가 바뀌지 않도록 공유기에서 DHCP 예약(고정 IP)을 설정하세요. IP가 바뀌면 태그를 다시 기록해야 합니다.'),
                  Text(
                    '• 방화벽: Windows 는 처음 실행 시 "개인 네트워크 허용". 안 되면 Windows Defender 방화벽 > 고급 설정 > 인바운드 규칙에서 TCP 포트 허용. '
                    'macOS 는 "들어오는 연결 허용" 창에서 허용(시스템 설정 > 네트워크 > 방화벽).',
                  ),
                  Text('• 인터넷이 없는 Wi-Fi에서는 스마트폰이 자동으로 모바일 데이터로 바꿀 수 있습니다. 모바일 데이터를 끄거나 "인터넷 없이 연결 유지"를 선택하도록 안내하세요. 실제 기기별로 꼭 사전 테스트하세요.'),
                  Text('• 외부 인터넷 공개·공유기 포트포워딩은 하지 마세요(이 프로그램도 자동으로 하지 않습니다).'),
                  Text('• 학원 Wi-Fi의 HTTP 통신은 암호화되지 않습니다. 학생에게는 행사 전용 숫자 비밀번호만 쓰도록 안내하세요.'),
                ],
              ),
            ),
          ],
        ),
        Panel(
          title: '📶 학원 Wi-Fi 연결 QR (모바일 데이터 쓰는 학생용)',
          children: [
            const Muted(
              '모바일 데이터(LTE·5G)로는 학원 서버에 접속할 수 없습니다. 여기에 학생이 쓸 Wi-Fi 를 넣으면 카메라로 찍기만 하면 연결되는 QR 이 만들어집니다'
              '(삼성·아이폰 기본 카메라 지원). 1·2층 Wi-Fi 가 다르면 서버에 접속되는 쪽(또는 행사용 Wi-Fi)을 넣으세요.',
            ),
            const SizedBox(height: 6),
            RowWrap(
              children: [
                LimitedTextField(label: 'Wi-Fi 이름(SSID)', controller: _ssid, maxLength: 63, width: 240, hint: '예: Academy_2F'),
                LimitedTextField(label: '비밀번호', controller: _wpw, maxLength: 63, width: 240, hint: 'Wi-Fi 비밀번호'),
                const Text('보안 방식'),
                DropdownButton<String>(
                  value: _wsec,
                  items: const [
                    DropdownMenuItem(value: 'WPA', child: Text('WPA/WPA2/WPA3 (대부분)')),
                    DropdownMenuItem(value: 'WEP', child: Text('WEP')),
                    DropdownMenuItem(value: 'nopass', child: Text('비밀번호 없음')),
                  ],
                  onChanged: (v) => setState(() => _wsec = v ?? 'WPA'),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Checkbox(value: _whidden, onChanged: (v) => setState(() => _whidden = v ?? false)),
                    const Text('숨김 Wi-Fi'),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 6),
            RowWrap(
              children: [
                FilledButton(onPressed: _saveWifi, child: const Text('저장')),
                if ('${s['wifi_ssid'] ?? ''}'.isNotEmpty) AdminImage(api: api, path: '/api/admin/wifi_qr.png?t=$_qrNonce', width: 110, height: 110),
                OutlinedButton(
                  key: const Key('print-poster'),
                  onPressed: () => printPdf(context, ref, (ps) => ps.entrancePoster()),
                  child: const Text('Wi-Fi 안내 포스터 인쇄'),
                ),
                TextButton(
                  onPressed: () => openPrintPage(api, '/admin/print/wifi', dataDir: dataDir, name: 'wifi'),
                  child: const Text('브라우저로 열기'),
                ),
              ],
            ),
            const Muted('저장하면 NFC 카드 안내 인쇄물에도 "먼저 학원 Wi-Fi「이름」에 연결하세요"가 들어갑니다. 선생님 휴대폰 화면의 📶 버튼으로도 QR 을 보여 줄 수 있습니다.'),
          ],
        ),
        Panel(
          key: const Key('remote-admin-panel'),
          title: '📱 원격 관리 (선생님 휴대폰·다른 컴퓨터)',
          children: [
            const Text('이 컴퓨터의 관리자 화면은 이 프로그램 안에 있습니다(앱이 자기 서버에 localhost 로 접속). 학생 휴대폰 화면에는 관리자 기능이 없습니다.'),
            const SizedBox(height: 4),
            const Text(
              '다른 기기는 예전 정책 그대로 관리자 비밀번호로 로그인해 쓸 수 있습니다: 선생님 휴대폰 화면(/teacher — 코인·별 지급, 코인 대결, 도움 요청, 🎁 수령), '
              '선물 수령 화면(/admin/pickup), 브라우저 관리자 화면(/admin).',
            ),
            const SizedBox(height: 4),
            const Muted(
              '보안 규칙(예전과 동일): 최초 관리자 비밀번호 설정·학생 비밀번호 확인·로그인 카드 인쇄·명단 등록 결과 파일은 서버 컴퓨터(이 프로그램)에서만 됩니다. '
              '관리자 로그인 5회 실패 시 1분 대기. 관리자 비밀번호를 바꾸면 다른 기기의 관리자 로그인이 해제됩니다. 학원 Wi-Fi HTTP 는 암호화되지 않으므로 '
              '관리자 비밀번호는 다른 곳에서 쓰지 않는 것으로 정하세요.',
            ),
            const SizedBox(height: 6),
            RowWrap(
              children: [
                AdminImage(api: api, path: '/api/admin/teacher_qr.png', width: 110, height: 110),
                Text('선생님 휴대폰 주소: $baseUrl/teacher'),
              ],
            ),
          ],
        ),
        Panel(
          title: '관리자 비밀번호 · 백업',
          children: [
            RowWrap(
              children: [
                SizedBox(
                  width: 200,
                  child: TextField(
                    controller: _oldPw,
                    obscureText: true,
                    decoration: const InputDecoration(hintText: '현재 비밀번호', border: OutlineInputBorder(), isDense: true),
                  ),
                ),
                SizedBox(
                  width: 220,
                  child: TextField(
                    controller: _newPw,
                    obscureText: true,
                    decoration: const InputDecoration(hintText: '새 비밀번호(6자 이상)', border: OutlineInputBorder(), isDense: true),
                  ),
                ),
                OutlinedButton(
                  onPressed: () async {
                    final r = await api.post('/api/admin/password', {'old': _oldPw.text, 'new': _newPw.text});
                    if (!context.mounted) return;
                    if (await showResult(context, r)) {
                      _oldPw.clear();
                      _newPw.clear();
                    }
                  },
                  child: const Text('비밀번호 변경'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            RowWrap(
              children: [
                OutlinedButton(
                  onPressed: () async {
                    final r = await api.post('/api/admin/backup', {});
                    if (context.mounted) await showResult(context, r);
                  },
                  child: const Text('지금 DB 백업'),
                ),
                OutlinedButton(onPressed: () => openFolder(_dataDir ?? dataDir), child: const Text('데이터 폴더 열기')),
                Muted('데이터 폴더: $_dataDir (프로그램 업데이트·재설치 시에도 유지) · 버전 $_version'),
              ],
            ),
          ],
        ),
      ],
    );
  }
}
