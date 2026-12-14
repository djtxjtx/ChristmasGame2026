/// 산타의 눈길 달리기 — 물리·장애물·충돌·점수 (화면과 분리된 순수 로직).
///
/// legacy games/santa_run/game.js 를 한 줄씩 옮겼다. 같은 난수 열·같은 프레임의 같은 입력이면 legacy 와 같은
/// 결과가 나온다 (test/equivalence_test.dart 가 legacy JS 실행 결과와 비교).
///
/// 세계 좌표는 미터(m). 점수 = 달린 거리(m, 버림) + 선물 수 × gift_points.
/// 보조 모드에서는 서버가 둥실 점프·미리 알림·2단 점프를 켠다(adjust: assist). 도전 모드는 속도 +15%, 간격 ÷1.15, 시간 −20%.
/// 큰 터치(lv1·보조): 슬라이딩 버튼 128×80px, 부딪힌 뒤 무적 2초.
library;

import 'rng.dart';

class Obstacle {
  Obstacle.branch(this.x)
      : type = 'branch',
        w = 1.4,
        bottom = 1.05,
        top = 4.5;
  Obstacle.drift(this.x, bool big)
      : type = 'drift',
        w = big ? 1.3 : 1.0,
        bottom = 0,
        top = big ? 0.85 : 0.7;
  final String type;
  final double x, w, bottom, top;
  bool hit = false;
}

class Gift {
  Gift(this.x, this.h, this.ph);
  final double x, h, ph;
  bool got = false;
}

class Particle {
  Particle(this.x, this.h, this.vx, this.vh);
  double x, h, vx, vh, life = 0.5;
}

class Flake {
  Flake(this.x, this.y, this.s, this.v);
  double x, y;
  final double s, v;
}

/// JS `+v || d`
double _num(Object? v, double d) {
  final x = v is num ? v.toDouble() : 0.0;
  return (x == 0 || x.isNaN) ? d : x;
}

class SantaSim {
  SantaSim({
    required Map<String, dynamic> settings,
    required this.rnd,
    required this.now,
    required this.big,
    this.lowFx = false,
    this.isPaused,
    this.onVibrate,
  }) {
    final s = settings;
    timeLimit = _max(5, _num(s['time_limit'], 60));
    lives0 = _max(1, _num(s['lives'], 1).roundToDouble()).toInt();
    vmax = _max(1, _min(14, _num(s['max_speed'], 10)));
    v0 = _min(vmax, _num(s['start_speed'], 6));
    vg = _max(0, _num(s['speed_gain'], 0));
    gap = _max(0.8, _num(s['obstacle_gap'], 1.3));
    high = _max(0, _min(0.9, _num(s['high_ratio'], 0)));
    dj = _num(s['double_jump'], 0) != 0 ? 1 : 0;
    gp = _max(0, _num(s['gift_points'], 0).roundToDouble()).toInt();
    warn = s['warn'] != null ? (_num(s['warn'], 0) != 0) : true;
    invulnSec = big ? 2.0 : 1.5;
    float = _num(s['jump_float'], 0) != 0;
    grav = float ? 18 : 30;
    jumpV = float ? 8.0 : 9.6;
    jump2V = float ? 6.8 : 8.2;
    speed = v0;
    lives = lives0;
    jumpsLeft = 1 + dj;
  }

  static double _max(double a, double b) => a > b ? a : b;
  static double _min(double a, double b) => a < b ? a : b;

  static const giftMinGap = 1.4; // 선물 최소 간격(초) — 점수 상한 계산에 쓰임
  static const viewM = 11.0, santaX = 2.4, santaW = 0.8, standH = 1.6, slideH = 0.72;

  final Rnd rnd;
  final double Function() now;
  final bool big, lowFx;
  final bool Function()? isPaused;
  final void Function(int ms)? onVibrate;

  late final double timeLimit, vmax, v0, vg, gap, high, invulnSec, grav, jumpV, jump2V;
  late final int lives0, dj, gp;
  late final bool warn, float;

  /// 화면 배율(px/m). 화면 밖으로 나간 장애물 정리에만 쓰인다 (legacy 와 같은 조건).
  double scale = 30;

  bool ended = false, over = false;
  double overAt = 0;
  double dist = 0, speed = 0, runT = 0;
  int lives = 0, hits = 0, gifts = 0;
  double y = 0, vy = 0;
  bool onGround = true;
  int jumpsLeft = 0;
  double invuln = 0;
  bool slideHeld = false;
  List<Obstacle> obstacles = [];
  List<Gift> giftsArr = [];
  final List<Particle> parts = [];
  final List<Flake> flakes = [];
  final List<String> hitLog = [];
  double nextObs = 17, giftTimer = 0, nextGiftIn = 2;
  bool warnBranch = false;
  double legPhase = 0, tutorial = 3.5;
  bool completed = false;

  double _rand(double a, double b) => a + rnd() * (b - a);
  bool get _paused => isPaused?.call() ?? false;

  int get score => dist.floor() + gifts * gp;

  /// legacy layout() 의 눈송이 (저사양 모드가 아니면, 처음 한 번)
  void init() {
    if (flakes.isEmpty && !lowFx) {
      for (var f = 0; f < 36; f++) {
        final x = rnd(), yy = rnd(), s = _rand(1, 2.6), v = _rand(0.04, 0.12);
        flakes.add(Flake(x, yy, s, v));
      }
    }
  }

  void _spawnObstacle() {
    final x = dist + viewM + 2;
    final isHigh = rnd() < high;
    if (isHigh) {
      obstacles.add(Obstacle.branch(x));
    } else {
      final isBig = rnd() < 0.35;
      obstacles.add(Obstacle.drift(x, isBig));
    }
    nextObs = dist + _max(gap * speed, 5.5) + _rand(0, 0.9) * speed;
  }

  bool _spawnGift() {
    final x = dist + viewM + 2;
    for (final o in obstacles) {
      if ((o.x - x).abs() < 2.2) return false;
    }
    if (nextObs - x < 2.2 && nextObs - x > -2.2) return false;
    final h = rnd() < 0.5 ? 0.45 : _rand(2.0, 2.5);
    giftsArr.add(Gift(x, h, rnd() * 6));
    return true;
  }

  /// 화면 위쪽 톡 → 점프 (공중에서 한 번 더 → 2단 점프)
  void tapJump() {
    tutorial = _min(tutorial, 0.6);
    _jump();
  }

  void _jump() {
    if (over || ended || _paused) return;
    if (onGround) {
      vy = jumpV;
      onGround = false;
      jumpsLeft = dj;
    } else if (jumpsLeft > 0) {
      vy = jump2V;
      jumpsLeft--;
      _puff(santaX, y, 4);
    }
  }

  /// 슬라이딩 버튼 누름
  void slideDown() {
    if (slideHeld) return;
    slideHeld = true;
    if (!onGround && vy > -14) vy = -14; // 공중이면 빠르게 착지
  }

  void slideUp() => slideHeld = false;

  void _puff(double wx, double h, int n) {
    if (lowFx) return;
    for (var i = 0; i < n; i++) {
      final vx = _rand(-2, 1), vh = _rand(0.5, 2.5);
      parts.add(Particle(wx, h + 0.1, vx, vh));
    }
  }

  bool get sliding => slideHeld && onGround;

  /// legacy tick(dt) → update(dt). 끝낼 때가 되면 true.
  bool tick(double dt) {
    if (!lowFx) {
      for (final f in flakes) {
        f.y += f.v * dt;
        f.x -= f.v * 0.5 * dt;
        if (f.y > 1) f.y = 0;
        if (f.x < 0) f.x = 1;
      }
    }
    final t = now();
    final left = timeLimit - t;
    if (!over) {
      runT += dt;
      speed = _min(vmax, v0 + vg * runT);
      dist += speed * dt;
      legPhase += dt * speed * 1.6;
      if (!onGround) {
        vy -= grav * dt;
        y += vy * dt;
        if (y <= 0) {
          y = 0;
          vy = 0;
          onGround = true;
          jumpsLeft = 1 + dj;
          _puff(santaX + dist, 0, 3);
        }
      }
      if (dist >= nextObs) _spawnObstacle();
      giftTimer += dt;
      if (giftTimer >= nextGiftIn) {
        if (_spawnGift()) {
          giftTimer = 0;
          nextGiftIn = _rand(giftMinGap, 2.8);
        } else {
          giftTimer = nextGiftIn - 0.15;
        }
      }
      if (invuln > 0) invuln -= dt;
      _collide();
      if (left <= 0) {
        over = true;
        overAt = t;
      }
      if (warn) {
        var br = false;
        for (final o in obstacles) {
          final ahead = o.x - (dist + santaX);
          if (o.type == 'branch' && !o.hit && ahead > -0.5 && ahead < speed * 1.3) br = true;
        }
        warnBranch = br;
      }
    }
    obstacles = [for (final o in obstacles) if ((o.x + o.w - dist) * scale > -20) o];
    giftsArr = [for (final g in giftsArr) if (!g.got && (g.x - dist) * scale > -20) g];
    for (var i = parts.length - 1; i >= 0; i--) {
      final p = parts[i];
      p.life -= dt;
      p.x += p.vx * dt;
      p.h += p.vh * dt;
      p.vh -= 6 * dt;
      if (p.life <= 0) parts.removeAt(i);
    }
    if (tutorial > 0) tutorial -= dt;
    if (over && t - overAt > 0.8 && !completed) {
      completed = true;
      return true;
    }
    return false;
  }

  double get timeLeft => timeLimit - now();

  void _collide() {
    final sh = sliding ? slideH : standH;
    final l = dist + santaX - santaW / 2 + 0.12, r = dist + santaX + santaW / 2 - 0.12;
    final b = y + 0.08, t = y + sh - 0.1;
    for (final o in obstacles) {
      if (o.hit || o.x + 0.1 > r || o.x + o.w - 0.1 < l) continue;
      final ob = o.type == 'branch' ? o.bottom : 0.0, ot = o.top;
      if (t > ob && b < ot) {
        o.hit = true;
        if (invuln > 0) continue;
        hits++;
        lives--;
        invuln = invulnSec;
        hitLog.add(o.type + (sliding ? '/slide' : '') + (onGround ? '' : '/air'));
        onVibrate?.call(120);
        _puff(dist + santaX, y + 0.8, 8);
        if (lives <= 0) {
          over = true;
          overAt = now();
        }
      }
    }
    for (final gf in giftsArr) {
      if (gf.got) continue;
      if (gf.x + 0.35 > l - 0.15 && gf.x - 0.35 < r + 0.15 && gf.h + 0.35 > b && gf.h - 0.35 < t + 0.1) {
        gf.got = true;
        gifts++;
        onVibrate?.call(20);
        _puff(gf.x, gf.h, 5);
      }
    }
  }

  /// 목숨이 4개 이상이면 좁은 화면(320px)에서 잘리지 않게 '❤️×5' 처럼 줄여 쓴다
  String get livesText {
    final l = lives < 0 ? 0 : lives;
    return lives0 <= 3 ? '❤️' * l + '🖤' * (lives0 - l < 0 ? 0 : lives0 - l) : (l > 0 ? '❤️×$l' : '🖤×0');
  }

  void pause() => slideHeld = false;

  void end() => ended = true;

  /// legacy submit()
  Map<String, int> result() => {'score': score, 'distance': dist.floor(), 'gifts': gifts, 'hits': hits};
}
