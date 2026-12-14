/// 관리자 로그인 / 최초 비밀번호 설정 (legacy static/admin/admin_login.html, mode = login | setup).
/// 앱은 서버 컴퓨터 자신(localhost)이므로 legacy 의 remote_setup(다른 기기에서 첫 설정 불가) 화면은 나오지 않는다.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/providers.dart';

class AdminLoginScreen extends ConsumerStatefulWidget {
  final AdminAuthState state;
  const AdminLoginScreen({super.key, required this.state});
  @override
  ConsumerState<AdminLoginScreen> createState() => _AdminLoginScreenState();
}

class _AdminLoginScreenState extends ConsumerState<AdminLoginScreen> {
  final _pw = TextEditingController();
  final _pw2 = TextEditingController();

  @override
  void dispose() {
    _pw.dispose();
    _pw2.dispose();
    super.dispose();
  }

  bool get _setup => widget.state.phase == AdminPhase.setup;

  Future<void> _submit() async {
    final n = ref.read(adminAuthProvider.notifier);
    final ok = _setup ? await n.setup(_pw.text, _pw2.text) : await n.login(_pw.text);
    if (ok) {
      _pw.clear();
      _pw2.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    return Center(
      child: SingleChildScrollView(
        child: Card(
          key: Key(_setup ? 'admin-setup-form' : 'admin-login-form'),
          margin: const EdgeInsets.all(24),
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: SizedBox(
              width: 380,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('🎄 교사용 관리자', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 12),
                  if (_setup)
                    const Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: '처음 실행입니다. ',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          TextSpan(text: '관리자 비밀번호(6자 이상)를 정해 주세요. 이 화면은 서버 컴퓨터에서만 보입니다.'),
                        ],
                      ),
                    )
                  else
                    const Text('관리자 비밀번호를 입력하세요.'),
                  const SizedBox(height: 14),
                  TextField(
                    key: const Key('admin-pw'),
                    controller: _pw,
                    obscureText: true,
                    autofocus: true,
                    decoration: const InputDecoration(labelText: '관리자 비밀번호', border: OutlineInputBorder()),
                    onSubmitted: (_) => _setup ? null : _submit(),
                  ),
                  if (_setup) ...[
                    const SizedBox(height: 10),
                    TextField(
                      key: const Key('admin-pw2'),
                      controller: _pw2,
                      obscureText: true,
                      decoration: const InputDecoration(labelText: '비밀번호 다시 입력', border: OutlineInputBorder()),
                      onSubmitted: (_) => _submit(),
                    ),
                  ],
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 22,
                    child: Text(
                      s.error ?? '',
                      key: const Key('admin-login-error'),
                      style: TextStyle(color: Colors.red.shade700),
                    ),
                  ),
                  FilledButton(key: const Key('admin-submit'), onPressed: s.busy ? null : _submit, child: Text(_setup ? '비밀번호 설정' : '로그인')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
