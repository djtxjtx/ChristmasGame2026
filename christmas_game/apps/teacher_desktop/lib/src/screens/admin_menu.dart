/// 관리자 메뉴 목록 (legacy admin.js TABS + 설정 화면을 나눈 것). **메뉴를 더하거나 순서를 바꿀 때만** 이 파일을 고친다.
/// 각 화면은 lib/src/screens/<이름>_screen.dart 한 파일 — 다른 작업자와 겹치지 않게 화면 파일만 고치면 된다.
library;

import 'package:material_ui/material_ui.dart';

import 'awards_screen.dart';
import 'dashboard_screen.dart';
import 'event_results_screen.dart';
import 'games_screen.dart';
import 'help_texts_screen.dart';
import 'levels_screen.dart';
import 'network_settings_screen.dart';
import 'operation_settings_screen.dart';
import 'orders_screen.dart';
import 'pickup_screen.dart';
import 'products_screen.dart';
import 'promo_screen.dart';
import 'rank_groups_screen.dart';
import 'students_screen.dart';
import 'tags_screen.dart';

enum ScreenStatus { done, todo }

class AdminMenuEntry {
  final String key;
  final String label;
  final IconData icon;
  final Widget Function() builder;
  final ScreenStatus status;
  const AdminMenuEntry(this.key, this.label, this.icon, this.builder, {this.status = ScreenStatus.todo});
}

final List<AdminMenuEntry> adminMenus = [
  AdminMenuEntry('dash', '대시보드', Icons.dashboard_outlined, () => const DashboardScreen(), status: ScreenStatus.done),
  AdminMenuEntry('orders', '교환 승인', Icons.redeem_outlined, () => const OrdersScreen(), status: ScreenStatus.done),
  AdminMenuEntry('pickup', '선물 수령', Icons.qr_code_scanner, () => const PickupScreen(), status: ScreenStatus.done),
  AdminMenuEntry('students', '학생', Icons.people_outline, () => const StudentsScreen(), status: ScreenStatus.done),
  AdminMenuEntry('awards', '코인·별 지급', Icons.stars_outlined, () => const AwardsScreen(), status: ScreenStatus.done),
  AdminMenuEntry('games', '미니게임 관리', Icons.sports_esports_outlined, () => const GamesScreen(), status: ScreenStatus.done),
  AdminMenuEntry('tags', 'NFC 태그 관리', Icons.nfc, () => const TagsScreen(), status: ScreenStatus.done),
  AdminMenuEntry('products', '상품', Icons.card_giftcard, () => const ProductsScreen(), status: ScreenStatus.done),
  AdminMenuEntry('promo', '협찬·홍보 관리', Icons.campaign_outlined, () => const PromoScreen(), status: ScreenStatus.done),
  AdminMenuEntry('event', '행사 종료·시상·결과', Icons.emoji_events_outlined, () => const EventResultsScreen(), status: ScreenStatus.done),
  AdminMenuEntry('network', '네트워크 설정', Icons.wifi, () => const NetworkSettingsScreen(), status: ScreenStatus.done),
  AdminMenuEntry('operation', '운영 설정', Icons.tune, () => const OperationSettingsScreen(), status: ScreenStatus.done),
  AdminMenuEntry('levels', '학년·단계', Icons.stairs_outlined, () => const LevelsScreen(), status: ScreenStatus.done),
  AdminMenuEntry('rank_groups', '랭킹 학년대', Icons.leaderboard_outlined, () => const RankGroupsScreen(), status: ScreenStatus.done),
  AdminMenuEntry('help_texts', '도움말 번역', Icons.translate, () => const HelpTextsScreen(), status: ScreenStatus.done),
];

AdminMenuEntry menuFor(String key) => adminMenus.firstWhere((m) => m.key == key, orElse: () => adminMenus.first);
