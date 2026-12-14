/// 서버 LAN IPv4 주소와 URL (Python app/netinfo.py). 외부 공개·포트포워딩은 하지 않는다.
///
/// Dart 의 네트워크 인터페이스 조회는 비동기라, [refreshLanIps] 가 주기적으로(서버 시작 시 + 60초마다)
/// 목록을 갱신하고 [lanIpv4Candidates] 는 마지막 결과를 돌려준다.
library;

import 'dart:io';

import 'package:cg_core/cg_core.dart';

import 'db.dart' as db;

List<String> _ips = [];

bool _isPrivate(InternetAddress a) {
  final b = a.rawAddress;
  return b[0] == 10 || (b[0] == 172 && b[1] >= 16 && b[1] <= 31) || (b[0] == 192 && b[1] == 168);
}

Future<void> refreshLanIps() async {
  try {
    final ifs = await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false, includeLinkLocal: false);
    final addrs = <InternetAddress>[];
    for (final i in ifs) {
      for (final a in i.addresses) {
        if (a.isLoopback || a.isLinkLocal) continue;
        if (!addrs.any((x) => x.address == a.address)) addrs.add(a);
      }
    }
    // 사설 주소(학원 내부망)를 우선
    addrs.sort((x, y) {
      final px = _isPrivate(x) ? 0 : 1, py = _isPrivate(y) ? 0 : 1;
      if (px != py) return px - py;
      return x.address.compareTo(y.address);
    });
    _ips = [for (final a in addrs) a.address];
  } catch (_) {
    // 그대로 둔다
  }
}

List<String> lanIpv4Candidates() => List.of(_ips);

String serverIp() {
  final override = pyStr(pyOr(db.getSetting('host_ip_override', ''), '')).trim();
  if (override.isNotEmpty) return override;
  return _ips.isNotEmpty ? _ips.first : '127.0.0.1';
}

String baseUrl() {
  final port = pyInt(db.getSetting('port', 8080));
  return 'http://${serverIp()}${port == 80 ? '' : ':$port'}';
}

/// 태그 URL 에는 태그 관리 코드만 넣는다.
String tagUrl(Object tag, [String? base]) {
  Object? g(String k) => tag is db.Row ? tag[k] : (tag as Map)[k];
  base = (base == null || base.isEmpty) ? baseUrl() : base;
  var url = '$base/t/${g('code')}';
  if (truthy(db.getSetting('tag_token_in_url', false)) && truthy(g('token'))) url += '?k=${g('token')}';
  return url;
}
