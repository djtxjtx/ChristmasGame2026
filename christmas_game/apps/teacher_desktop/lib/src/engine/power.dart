/// 절전 방지 · 배터리 경고 · 자동 실행 (운영체제별).
///
/// - Windows: 서버 패키지의 FFI `SetThreadExecutionState(ES_CONTINUOUS|ES_SYSTEM_REQUIRED)` (supervisor.preventSleep).
///   이 설정은 **부른 스레드**에 묶이므로 OS 스레드가 고정된 화면(메인) isolate 에서 부른다. 화면 꺼짐은 막지 않는다.
/// - macOS: `caffeinate -i -w <이 프로그램 PID>` 프로세스. -i = 시스템 유휴 잠자기 방지(화면 꺼짐 허용),
///   -w = 이 앱이 죽으면 caffeinate 도 스스로 끝남(남는 프로세스 없음). IOPMAssertion 은 네이티브 코드가 필요해 고르지 않았다.
/// - Linux(개발·테스트용): 아무것도 하지 않는다.
/// - 배터리: Windows 만 powershell 로 비동기 확인(서버 isolate 를 막지 않음). 다른 OS 는 null(알 수 없음).
/// - 자동 실행: Windows 시작프로그램 폴더 바로가기(서버 패키지 supervisor.setAutostart). macOS 는 아직 미지원(로그인 항목 안내).
// cg_server 는 공개 라이브러리 없이 lib/src 만 있다(bin/server.dart 도 같은 방식). 서버 패키지는 고치지 않는다.
// ignore_for_file: implementation_imports
library;

import 'dart:io';
import 'dart:isolate';

import 'package:cg_server/src/supervisor.dart' as supervisor;

abstract class PowerManager {
  /// 절전 방지를 켠다. 성공하면 true.
  Future<bool> preventSleep();
  Future<void> allowSleep();

  /// true = 충전기 빠짐, false = 전원 연결, null = 모름
  Future<bool?> onBattery();

  /// 이 운영체제에서 "컴퓨터 시작 시 자동 실행"을 지원하는지
  bool get autostartSupported;
  Future<bool> autostartEnabled();

  /// 자동 실행 켜기/끄기. 실패하면 예외.
  Future<void> setAutostart(bool on);

  /// 화면에 보일 설명 (예: "절전 방지: 켜짐 (Windows)")
  String describe(bool active);

  factory PowerManager.forPlatform() => _PlatformPower();
}

class _PlatformPower implements PowerManager {
  Process? _caffeinate;

  @override
  Future<bool> preventSleep() async {
    if (Platform.isWindows) return supervisor.preventSleep();
    if (Platform.isMacOS) {
      if (_caffeinate != null) return true;
      try {
        _caffeinate = await Process.start('/usr/bin/caffeinate', ['-i', '-w', '$pid']);
        return true;
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  @override
  Future<void> allowSleep() async {
    if (Platform.isWindows) {
      supervisor.allowSleep();
    } else if (Platform.isMacOS) {
      _caffeinate?.kill();
      _caffeinate = null;
    }
  }

  @override
  Future<bool?> onBattery() async {
    if (!Platform.isWindows) return null;
    try {
      final r = await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        'Add-Type -AssemblyName System.Windows.Forms; [System.Windows.Forms.SystemInformation]::PowerStatus.PowerLineStatus',
      ]);
      final out = '${r.stdout}'.trim();
      if (out == 'Offline') return true;
      if (out == 'Online') return false;
    } catch (_) {}
    return null;
  }

  @override
  bool get autostartSupported => Platform.isWindows && supervisor.startupFolder() != null;

  @override
  Future<bool> autostartEnabled() async => autostartSupported && supervisor.autostartEnabled();

  @override
  Future<void> setAutostart(bool on) async {
    if (!autostartSupported) throw UnsupportedError('이 운영체제에서는 자동 실행을 설정할 수 없습니다.');
    // powershell 바로가기 만들기는 동기 실행(~1초)이라 짧은 isolate 에서 돌린다(화면 멈춤 방지).
    await Isolate.run(() => supervisor.setAutostart(on));
  }

  @override
  String describe(bool active) {
    if (Platform.isWindows) return active ? '절전 방지 켜짐 (화면 꺼짐은 허용)' : '절전 방지 꺼짐';
    if (Platform.isMacOS) return active ? '절전 방지 켜짐 (caffeinate, 화면 꺼짐은 허용)' : '절전 방지 꺼짐';
    return '절전 방지: 이 운영체제에서는 사용하지 않음';
  }
}
