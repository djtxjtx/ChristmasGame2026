// 회원가입·로그인 (legacy join.html / login.html / auth.js). 가입 항목은 이름(아이디)·학년·비밀번호 3가지뿐.
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../nav.dart';
import '../state.dart';
import '../text/cg_text.dart';
import '../text/fonts.dart';
import '../ui/help.dart';
import '../ui/nfc_guide.dart';
import '../ui/promo.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

class AuthPage extends ConsumerStatefulWidget {
  const AuthPage({super.key, required this.join, this.next});
  final bool join;
  final String? next;
  @override
  ConsumerState<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends ConsumerState<AuthPage> {
  final name = TextEditingController();
  final pin = TextEditingController();
  String eventName = '크리스마스 미션';
  List<Json> groups = const [];
  String? grade;
  String err = '';
  bool busy = false;
  bool signupClosed = false;
  late final String? next = safeNext(widget.next);

  @override
  void initState() {
    super.initState();
    name.addListener(_nameChanged);
    Api.get('/api/config').then((c) {
      if (!mounted) return;
      setState(() {
        if (c.s('event_name').isNotEmpty) eventName = c.s('event_name');
        if (widget.join) {
          if (c['allow_signup'] == false) {
            // legacy: 서버가 /join 대신 안내 화면을 보여 줌 (v3.5 현장 회원가입 꺼짐)
            signupClosed = true;
            err = '지금은 회원가입을 받지 않아요. 선생님께 말씀해 주세요.';
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                context.go(msgPath('선생님께 로그인 카드를 받으세요', '카드의 로그인 QR 을 찍거나 이름·비밀번호로 로그인해요.',
                    link: '/login', linkText: '로그인하기'));
              }
            });
          }
          groups = c.l('grade_groups');
          if (groups.isEmpty) groups = [{'name': '', 'grades': c['grades'] ?? []}];
        }
      });
    }).catchError((Object _) {});
  }

  /// 한글 입력: 조합 중에는 건드리지 않고, 조합이 끝난 뒤 공백만 제거 (legacy compositionend 와 같음)
  void _nameChanged() {
    final v = name.value;
    FontService.ensureFor(v.text);
    if (!v.composing.isValid || v.composing.isCollapsed) {
      final t = v.text.replaceAll(RegExp(r'\s+'), '');
      if (t != v.text) {
        name.value = TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
      }
    }
  }

  @override
  void dispose() {
    name.dispose();
    pin.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final n = name.text.replaceAll(RegExp(r'\s+'), '');
    final p = pin.text.trim();
    setState(() => err = '');
    if (!RegExp(r'^[가-힣]{2,10}$').hasMatch(n)) {
      setState(() => err = '이름은 한글 2~10자로 입력해 주세요.');
      return;
    }
    if (widget.join && grade == null) {
      setState(() => err = '학년을 선택해 주세요.');
      return;
    }
    if (!RegExp(r'^[0-9]{4,8}$').hasMatch(p)) {
      setState(() => err = '비밀번호는 숫자 4~8자리예요.');
      return;
    }
    setState(() => busy = true);
    try {
      final d = widget.join
          ? await Api.post('/api/signup', {'name': n, 'grade': grade, 'pin': p})
          : await Api.post('/api/login', {'name': n, 'pin': p});
      if (d.ok) {
        await ref.read(helpLangProvider.notifier).afterLogin(); // 도움말 언어: 기기 ↔ 계정 동기화
        if (!mounted) return;
        goPath(context, next ?? (widget.join ? '/map?welcome=1' : '/map'), replace: true);
        return;
      }
      setState(() {
        err = d.s('error', '다시 시도해 주세요.');
        busy = false;
      });
    } catch (_) {
      setState(() {
        err = '서버에 연결할 수 없어요. 학원 Wi-Fi를 확인해 주세요.';
        busy = false;
      });
    }
  }

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: CGText(t, style: const TextStyle(fontWeight: FontWeight.w700)),
      );

  Widget _hint(String t) => Padding(padding: const EdgeInsets.only(top: 3), child: Muted(t, size: 13.5));

  Widget _grades() {
    return Column(children: [
      for (final g in groups)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(children: [
            SizedBox(width: 38, child: CGText(g.s('name'), style: const TextStyle(fontWeight: FontWeight.w800, color: C.muted, fontSize: 14.5))),
            const SizedBox(width: 8),
            Expanded(
              child: Builder(builder: (context) {
                final gs = (g['grades'] as List? ?? const []).cast<Object>().map((e) => '$e').toList();
                final cols = 3; // 320px 에서도 버튼 폭 48px 이상 (초등 6개는 두 줄)
                return LayoutBuilder(builder: (c, cons) {
                  final w = (cons.maxWidth - 6 * (cols - 1)) / cols;
                  return Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final gr in gs)
                      SizedBox(
                        width: w,
                        child: Semantics(
                          container: true,
                          button: true,
                          inMutuallyExclusiveGroup: true,
                          selected: grade == gr,
                          label: '${g.s('name')} ${gr.substring(1)}학년',
                          excludeSemantics: true,
                          onTap: () => setState(() => grade = gr),
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => setState(() => grade = gr),
                            child: Container(
                              height: 52,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: grade == gr ? C.green : Colors.white,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: grade == gr ? C.green : C.line, width: 2),
                              ),
                              child: Text(gr.substring(1),
                                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: grade == gr ? Colors.white : C.ink)),
                            ),
                          ),
                        ),
                      ),
                  ]);
                });
              }),
            ),
          ]),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final join = widget.join;
    return PageShell(children: [
      const SnowTop(),
      const SizedBox(height: 6),
      H1(eventName, color: Colors.white, center: true),
      if (join) const NfcGuideCard(),
      CardBox(
        child: AutofillGroup(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: H2(join ? '🎅 회원가입' : '🔔 로그인')),
              HelpQ(join ? 'join' : 'login', light: true),
            ]),
            HelpLangSelector(account: false),
            if (!join && next != null) const Padding(padding: EdgeInsets.only(top: 4), child: Muted('로그인하면 방금 찾은 미션으로 바로 이동해요!')),
            const SizedBox(height: 12),
            _label('이름 (아이디)'),
            Semantics(
              label: '이름 (아이디)',
              child: TextField(
                key: const ValueKey('name'),
                controller: name,
                maxLength: 10,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.text,
                textInputAction: TextInputAction.next,
                autofillHints: join ? null : const [AutofillHints.username],
                style: const TextStyle(fontSize: 18),
                decoration: InputDecoration(hintText: join ? '예: 김산타' : '가입한 한글 이름', counterText: ''),
              ),
            ),
            if (join) _hint('한글 2~10자. 이 이름이 아이디이자 랭킹에 보이는 이름이에요.'),
            if (join) ...[
              const SizedBox(height: 12),
              _label('학년'),
              _grades(),
            ],
            const SizedBox(height: 12),
            _label('비밀번호'),
            Semantics(
              label: '비밀번호',
              child: TextField(
                key: const ValueKey('pin'),
                controller: pin,
                obscureText: true,
                maxLength: 8,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                autofillHints: join ? const [AutofillHints.newPassword] : const [AutofillHints.password],
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => busy ? null : _submit(),
                style: const TextStyle(fontSize: 18),
                decoration: const InputDecoration(hintText: '숫자 4~8자리', counterText: ''),
              ),
            ),
            if (join) _hint('행사 전용 숫자 비밀번호예요. 다른 곳에서 쓰는 비밀번호는 쓰지 마세요.'),
            Container(
              constraints: const BoxConstraints(minHeight: 22),
              margin: const EdgeInsets.symmetric(vertical: 6),
              child: Semantics(
                liveRegion: true,
                excludeSemantics: err.isNotEmpty,
                label: err.isEmpty ? null : 'error: $err',
                child: CGText(err, style: const TextStyle(color: C.red, fontWeight: FontWeight.w700)),
              ),
            ),
            Btn(join ? '가입하고 시작하기' : '로그인', block: true, onTap: busy || signupClosed ? null : _submit),
            const SizedBox(height: 14),
            if (join)
              Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, children: [
                const Muted('이미 가입했나요? '),
                _link('로그인', () => context.go('/login')),
              ])
            else ...[
              Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, children: [
                const Muted('처음이에요? '),
                _link('회원가입', () => context.go('/join')),
              ]),
              const Muted('비밀번호를 잊었다면 선생님께 말씀해 주세요.', center: true),
            ],
          ]),
        ),
      ),
      const PromoSlot('auth_footer'),
    ]);
  }

  Widget _link(String t, VoidCallback f) => Semantics(
        container: true,
        link: true,
        label: t,
        excludeSemantics: true,
        onTap: f,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: f,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: CGText(t, style: const TextStyle(decoration: TextDecoration.underline, color: C.ink, fontSize: 15.5, fontWeight: FontWeight.w700)),
          ),
        ),
      );
}
