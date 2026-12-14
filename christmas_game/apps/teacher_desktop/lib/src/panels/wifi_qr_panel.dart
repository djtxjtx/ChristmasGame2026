/// 📶 학원 Wi-Fi 연결 QR (legacy admin.js settings() 의 Wi-Fi 부분, 문구 그대로).
/// 관리자 화면에서만 보인다(Wi-Fi 비밀번호를 그대로 보여 주므로). 입력칸이 있어 스스로 한 번만 불러온다.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/providers.dart';
import '../util/files.dart';
import '../widgets/form_fields.dart';
import '../widgets/image_upload.dart';
import '../widgets/panel.dart';
import '../widgets/toast.dart';

class WifiQrPanel extends ConsumerStatefulWidget {
  const WifiQrPanel({super.key});
  @override
  ConsumerState<WifiQrPanel> createState() => _WifiQrPanelState();
}

class _WifiQrPanelState extends ConsumerState<WifiQrPanel> {
  final _ssid = TextEditingController();
  final _pw = TextEditingController();
  String _sec = 'WPA';
  bool _hidden = false;
  bool _hasSsid = false;
  bool _loaded = false;
  int _nonce = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _ssid.dispose();
    _pw.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final r = await ref.read(apiClientProvider).get('/api/admin/settings');
    if (!mounted || !r.ok) return;
    final s = (r['settings'] as Map).cast<String, Object?>();
    setState(() {
      _ssid.text = '${s['wifi_ssid'] ?? ''}';
      _pw.text = '${s['wifi_password'] ?? ''}';
      _sec = const ['WPA', 'WEP', 'nopass'].contains(s['wifi_security']) ? s['wifi_security'] as String : 'WPA';
      _hidden = s['wifi_hidden'] == true;
      _hasSsid = _ssid.text.isNotEmpty;
      _nonce++;
      _loaded = true;
    });
  }

  Future<void> _save() async {
    final r = await ref.read(apiClientProvider).post('/api/admin/settings', {
      'wifi_ssid': _ssid.text,
      'wifi_password': _pw.text,
      'wifi_security': _sec,
      'wifi_hidden': _hidden,
    });
    if (!mounted) return;
    if (await showResult(context, r)) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final api = ref.read(apiClientProvider);
    return Panel(
      key: const Key('wifi-qr-panel'),
      title: '📶 학원 Wi-Fi 연결 QR (모바일 데이터 쓰는 학생용)',
      children: !_loaded
          ? const [LinearProgressIndicator()]
          : [
              const Muted(
                '모바일 데이터(LTE·5G)로는 학원 서버에 접속할 수 없습니다. 여기에 학생이 쓸 Wi-Fi 를 넣으면 카메라로 찍기만 하면 연결되는 QR 이 만들어집니다'
                '(삼성·아이폰 기본 카메라 지원). 1·2층 Wi-Fi 가 다르면 서버에 접속되는 쪽(또는 행사용 Wi-Fi)을 넣으세요.',
              ),
              const SizedBox(height: 6),
              RowWrap(
                children: [
                  LimitedTextField(key: const Key('wifi-ssid'), label: 'Wi-Fi 이름(SSID)', controller: _ssid, maxLength: 63, width: 240, hint: '예: Academy_2F'),
                  LimitedTextField(key: const Key('wifi-password'), label: '비밀번호', controller: _pw, maxLength: 63, width: 240, hint: 'Wi-Fi 비밀번호'),
                  const Text('보안 방식'),
                  DropdownButton<String>(
                    key: const Key('wifi-security'),
                    value: _sec,
                    items: const [
                      DropdownMenuItem(value: 'WPA', child: Text('WPA/WPA2/WPA3 (대부분)')),
                      DropdownMenuItem(value: 'WEP', child: Text('WEP')),
                      DropdownMenuItem(value: 'nopass', child: Text('비밀번호 없음')),
                    ],
                    onChanged: (v) => setState(() => _sec = v ?? 'WPA'),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Checkbox(key: const Key('wifi-hidden'), value: _hidden, onChanged: (v) => setState(() => _hidden = v ?? false)),
                      const Text('숨김 Wi-Fi'),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 6),
              RowWrap(
                children: [
                  FilledButton(key: const Key('wifi-save'), onPressed: _save, child: const Text('저장')),
                  if (_hasSsid) AdminImage(key: const Key('wifi-qr'), api: api, path: '/api/admin/wifi_qr.png?t=$_nonce', width: 110, height: 110),
                  OutlinedButton(
                    onPressed: () => openPrintPage(api, '/admin/print/wifi', dataDir: ref.read(engineInfoProvider).dataDir, name: 'wifi'),
                    child: const Text('Wi-Fi 안내 포스터 인쇄'),
                  ),
                ],
              ),
              const Muted('저장하면 NFC 카드 안내 인쇄물에도 "먼저 학원 Wi-Fi「이름」에 연결하세요"가 들어갑니다. 선생님 휴대폰 화면의 📶 버튼으로도 QR 을 보여 줄 수 있습니다.'),
            ],
    );
  }
}
