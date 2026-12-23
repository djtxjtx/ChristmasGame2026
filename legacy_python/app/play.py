"""미션 진행·게임 세션·보상 지급 (공통 기능).

- 미션 수·완료율은 '현재 활성화된(보관되지 않은) 게임' 기준으로 매번 계산한다.
- 보관/비활성 게임으로 받은 별·코인·완료 기록은 지우거나 회수하지 않는다.
- 결과 제출은 submit_key 와 세션 상태 전이(트랜잭션)로 한 번만 보상한다.
"""
import json
import secrets
import time

from . import db, games_registry

TERMINAL = ("completed", "abandoned", "rejected", "expired")


def active_games():
    return db.q("SELECT * FROM games WHERE active=1 AND archived=0 ORDER BY sort_order, created_at")


def game_row(game_id):
    return db.q1("SELECT * FROM games WHERE id=?", (game_id,))


def tags_by_game():
    out = {}
    for t in db.q("SELECT * FROM tags WHERE kind='GAME' AND game_id IS NOT NULL ORDER BY code"):
        out.setdefault(t["game_id"], []).append(t)
    return out


def mission_ids(conn=None):
    """미션 수에 들어가는 ID: 활성 게임 + '미션 수에 포함' 을 켠 현장 보드게임(v4.1, 기본 미포함)."""
    from . import stations
    c = conn or db.connect()
    ids = [r["id"] for r in c.execute("SELECT id FROM games WHERE active=1 AND archived=0 ORDER BY sort_order, created_at")]
    return ids + stations.mission_station_ids(c)


def progress(student_id):
    ids = mission_ids()
    done = set()
    if ids and student_id:
        marks = ",".join("?" * len(ids))
        for r in db.q(
            f"SELECT game_id FROM completions WHERE student_id=? AND completed=1 AND game_id IN ({marks})",
            [student_id] + ids,
        ):
            done.add(r["game_id"])
    total = len(ids)
    return {
        "total": total,
        "completed": len(done),
        "remaining": total - len(done),
        "rate": round(100 * len(done) / total) if total else 0,
        "done_ids": done,
        "all_complete": total > 0 and len(done) == total,
    }


def student_summary(st):
    from . import shop, shopflag
    shop_on = shopflag.enabled()
    reserved = shop.reserved_coins(db.connect(), st["id"])
    balance = st["coins_earned"] - st["coins_spent"]
    return {
        "id": st["id"],
        "name": st["name"],
        "grade": st["grade"],
        "coins_earned": st["coins_earned"],
        "coins_balance": balance,
        "coins_reserved": reserved,
        "coins_available": balance - reserved,
        "stars": st["stars"],
        # v4.1.10: 화면에 보일 코인 — 상점 켬 = 사용 가능 코인, 상점 끔 = 누적 코인(랭킹 점수) + "코인 · 랭킹에 반영돼요"
        "shop_enabled": shop_on,
        # v4.2.0 산타 마켓 사용 중(상점 끔) = 쓸 수 있는 코인(누적 − 마켓에서 쓴 코인)
        "coins_shown": (balance - reserved) if (shop_on or shopflag.market_in_use()) else st["coins_earned"],
        "market_enabled": (not shop_on) and shopflag.market_in_use(),
        "coin_suffix": shopflag.text("coin_suffix", shop_on),
    }


def visited_games(student_id):
    return {r["game_id"] for r in db.q("SELECT game_id FROM tag_visits WHERE student_id=? AND game_id IS NOT NULL", (student_id,))}


def can_play(student_id, game, mode=None, prog=None):
    """(가능 여부, 이유). 모드: free 자유 / tour NFC 투어 / ordered 지정 순서."""
    if not game or game["archived"]:
        return False, "현재 운영하지 않는 미션입니다."
    if not game["active"]:
        return False, "현재 운영하지 않는 미션입니다."
    if game["paused"]:
        return False, "이 미션은 잠시 쉬는 중이에요. 다른 미션을 먼저 해 보세요!"
    if game["stop_at_limit"] and game["reward_limit"] > 0 and student_id:   # v4.10.0 성공한 횟수만 센다(실패는 다시 도전 가능)
        r = db.q1("SELECT rewarded_plays FROM completions WHERE student_id=? AND game_id=?", (student_id, game["id"]))
        if r and r["rewarded_plays"] >= game["reward_limit"]:
            return False, f"이 게임은 {game['reward_limit']}번 모두 성공했어요! 다른 게임에 도전해 보세요."
    if game["max_concurrent"] and game["max_concurrent"] > 0:
        cnt = db.q1(
            "SELECT COUNT(*) AS c FROM play_sessions WHERE game_id=? AND preview=0 AND status IN ('active','paused')"
            " AND student_id<>? AND last_seen>?",
            (game["id"], student_id or -1, time.time() - 180),
        )["c"]
        if cnt >= game["max_concurrent"]:
            return False, "지금 이 미션에 친구들이 많아요. 잠시 후 다시 와 주세요!"
    mode = mode or db.get_setting("mode", "tour")
    if mode == "tour":
        if game["id"] not in visited_games(student_id):
            return False, "이 미션은 설치된 NFC 태그를 찾아 스마트폰을 대면 열려요!"
    elif mode == "ordered":
        prog = prog or progress(student_id)
        for g in active_games():
            if g["id"] in prog["done_ids"]:
                continue
            if g["id"] != game["id"]:
                return False, f"순서대로 진행해요. 먼저 '{g['name']}' 미션을 완료해 주세요."
            break
    return True, ""


def record_tag_visit(student_id, tag):
    now = time.time()
    with db.tx() as c:
        c.execute(
            "INSERT INTO tag_visits(student_id,tag_code,game_id,first_at,last_at) VALUES(?,?,?,?,?)"
            " ON CONFLICT(student_id,tag_code) DO UPDATE SET last_at=excluded.last_at, count=count+1, game_id=excluded.game_id",
            (student_id, tag["code"], tag["game_id"], now, now),
        )


def game_settings(game, difficulty):
    mod = games_registry.get_module(game["module"])
    if not mod:
        return None, None
    saved = json.loads(game["settings_json"] or "{}")
    return mod, games_registry.effective_settings(mod["manifest"], saved, difficulty)


def _active_sec(s, now):
    paused = s["paused_total"] + ((now - s["paused_at"]) if s["status"] == "paused" and s["paused_at"] else 0)
    return max(0.0, now - s["started_at"] - paused)


def start_session(student_id, game, difficulty, preview=False, mode="normal", coin_pct=100, base_level=None):
    mod, settings = game_settings(game, difficulty)
    if not mod or not mod["valid"]:
        return None, "게임 모듈을 찾을 수 없거나 설정이 올바르지 않습니다."
    from . import levels
    settings = levels.apply_mode(mod["manifest"], settings, mode)   # 보조(+시간·도움) / 도전(−시간·+속도)
    now = time.time()
    sid = secrets.token_urlsafe(18)
    key = secrets.token_urlsafe(12)
    with db.tx() as c:
        if student_id is not None and not preview:
            # 다른 NFC 게임에 접속하면 이전 진행 중 세션은 안전하게 종료(보상 없음)
            c.execute(
                "UPDATE play_sessions SET status='abandoned', ended_at=?, reject_reason='다른 게임 시작' "
                "WHERE student_id=? AND preview=0 AND status IN ('active','paused')",
                (now, student_id),
            )
        c.execute(
            "INSERT INTO play_sessions(id,student_id,game_id,module,difficulty,preview,status,started_at,last_seen,settings_json,submit_key,"
            "mode,coin_pct,base_level) VALUES(?,?,?,?,?,?,'active',?,?,?,?,?,?,?)",
            (sid, student_id, game["id"], game["module"], difficulty, 1 if preview else 0, now, now,
             json.dumps(settings, ensure_ascii=False), key, mode, int(coin_pct), base_level or difficulty),
        )
    return {"session_id": sid, "submit_key": key, "settings": settings, "difficulty": difficulty, "mode": mode, "coin_pct": int(coin_pct),
            "preview": bool(preview)}, None


def get_session(sid):
    return db.q1("SELECT * FROM play_sessions WHERE id=?", (sid,))


def pause_session(sid, owner_ok):
    now = time.time()
    with db.tx() as c:
        s = c.execute("SELECT * FROM play_sessions WHERE id=?", (sid,)).fetchone()
        if not s or not owner_ok(s) or s["status"] != "active":
            return False
        c.execute("UPDATE play_sessions SET status='paused', paused_at=?, pause_count=pause_count+1, last_seen=? WHERE id=?",
                  (now, now, sid))
    return True


def resume_session(sid, owner_ok):
    now = time.time()
    max_pause = float(db.get_setting("max_pause_sec", 300))
    with db.tx() as c:
        s = c.execute("SELECT * FROM play_sessions WHERE id=?", (sid,)).fetchone()
        if not s or not owner_ok(s):
            return {"ok": False, "error": "세션을 찾을 수 없어요."}
        if s["status"] == "active":
            return {"ok": True}
        if s["status"] != "paused":
            return {"ok": False, "expired": True, "error": "이 게임은 이미 끝났어요. 다시 도전해 주세요!"}
        total = s["paused_total"] + (now - (s["paused_at"] or now))
        if total > max_pause:
            c.execute("UPDATE play_sessions SET status='expired', ended_at=?, paused_total=?, reject_reason='일시정지 시간 초과' WHERE id=?",
                      (now, total, sid))
            return {"ok": False, "expired": True, "error": "너무 오래 멈춰 있어서 이번 게임은 종료되었어요. 다시 도전해 주세요!"}
        c.execute("UPDATE play_sessions SET status='active', paused_at=NULL, paused_total=?, last_seen=? WHERE id=?",
                  (total, now, sid))
    return {"ok": True}


def abandon_session(sid, owner_ok):
    with db.tx() as c:
        s = c.execute("SELECT * FROM play_sessions WHERE id=?", (sid,)).fetchone()
        if not s or not owner_ok(s) or s["status"] in TERMINAL:
            return False
        c.execute("UPDATE play_sessions SET status='abandoned', ended_at=?, reject_reason='학생이 나감' WHERE id=?",
                  (time.time(), sid))
    return True


def expire_idle_sessions():
    limit = float(db.get_setting("session_idle_expire_sec", 900))
    now = time.time()
    with db.tx() as c:
        c.execute(
            "UPDATE play_sessions SET status='expired', ended_at=?, reject_reason='장시간 응답 없음' "
            "WHERE status IN ('active','paused') AND COALESCE(last_seen, started_at) < ?",
            (now, now - limit - float(db.get_setting("max_pause_sec", 300))),
        )


def next_hint(student_id):
    prog = progress(student_id)
    if prog["all_complete"]:
        from . import shopflag   # v4.1.10: 상점 켬/끔 문구(seed/shop_texts.json)
        return shopflag.text("play_all_complete")
    mode = db.get_setting("mode", "tour")
    if mode != "ordered":   # 붐비지 않는 미션 안내 (app/crowd.py) — 지정 순서 모드는 순서 우선
        from . import crowd
        rec = crowd.recommend(student_id, prog)
        if rec:
            return rec["text"]
    tbg = tags_by_game()
    for g in active_games():
        if g["id"] in prog["done_ids"]:
            continue
        place = g["hint"] or ", ".join(t["location"] for t in tbg.get(g["id"], []) if t["location"])
        if mode == "ordered":
            return f"다음 미션: {g['name']}" + (f" — {place}" if place else "")
        return f"아직 남은 미션: {g['name']}" + (f" (힌트: {place})" if place else "")
    return ""


def submit_result(sid, submit_key, result, owner_ok):
    """결과 제출. 같은 세션을 다시 제출하면 처음 계산한 응답을 그대로 돌려준다(중복 지급 없음)."""
    now = time.time()
    with db.tx() as c:
        s = c.execute("SELECT * FROM play_sessions WHERE id=?", (sid,)).fetchone()
        if not s or not owner_ok(s):
            return {"ok": False, "error": "게임 기록을 찾을 수 없어요."}, 404
        if s["submit_key"] != submit_key:
            return {"ok": False, "error": "잘못된 제출입니다."}, 403
        if s["status"] == "completed":
            resp = json.loads(s["response_json"] or '{"ok": true}')
            resp["duplicate"] = True
            return resp, 200
        if s["status"] in ("abandoned", "expired", "rejected"):
            msg = {
                "abandoned": "다른 게임을 시작해서 이 게임은 종료되었어요.",
                "expired": "시간이 너무 지나 이 게임은 종료되었어요.",
                "rejected": "이 게임 결과는 인정되지 않았어요.",
            }[s["status"]]
            return {"ok": False, "error": msg + " 다시 도전해 주세요!"}, 409
        end_t = s["paused_at"] if s["status"] == "paused" and s["paused_at"] else now
        active = max(0.0, end_t - s["started_at"] - s["paused_total"])
        game = c.execute("SELECT * FROM games WHERE id=?", (s["game_id"],)).fetchone()
        mod = games_registry.get_module(s["module"])
        settings = json.loads(s["settings_json"])
        if not mod or not game:
            return {"ok": False, "error": "게임 정보를 찾을 수 없어요."}, 404
        ok, reason, clean = games_registry.validate_result(mod["manifest"], settings, result, active)
        if not ok:
            c.execute(
                "UPDATE play_sessions SET status='rejected', ended_at=?, active_sec=?, result_json=?, reject_reason=? WHERE id=?",
                (now, active, json.dumps(result, ensure_ascii=False)[:2000], reason, sid),
            )
            return {"ok": False, "error": "결과를 확인할 수 없어 인정되지 않았어요. (" + reason + ")"}, 422
        score = clean["score"]
        stars = games_registry.stars_for(score, settings)
        from . import event_state
        if not s["preview"] and s["student_id"] is not None and not event_state.reward_allowed(s["started_at"], now):
            # v3.6: 행사 종료 후 보상 유예 시간이 지난 제출 — 기록·보상 없이 안내만
            unit = mod["manifest"].get("score_unit", "점")
            resp = {"ok": True, "preview": False, "event_ended": True, "event_msg": event_state.ended_msg(),
                    "result": {"score": score, "score_text": f"{score}{unit}", "stars": stars, "coins": 0,
                               "coin_note": "행사가 끝나 보상이 지급되지 않았어요.", "completed": False}}
            c.execute(
                "UPDATE play_sessions SET status='completed', ended_at=?, active_sec=?, result_json=?, score=?, stars=?, coins=0,"
                " paused_at=NULL, reject_reason='행사 종료 후 제출', response_json=? WHERE id=?",
                (now, active, json.dumps(clean), score, stars, json.dumps(resp, ensure_ascii=False), sid),
            )
            return resp, 200
        coins = 0
        coin_note = ""
        completed_now = stars >= max(0, game["min_stars_complete"])
        bonus = 0
        santa_bonus = 0
        item_drop = None
        rank_before = None
        if not s["preview"] and s["student_id"] is not None:
            from . import rank_groups   # v3.4: 게임 전 학년대 순위(결과 화면 '순위가 N계단 올랐어요!')
            rank_before = rank_groups.position(s["student_id"], c)
            comp = c.execute("SELECT * FROM completions WHERE student_id=? AND game_id=?",
                             (s["student_id"], game["id"])).fetchone()
            rewarded = comp["rewarded_plays"] if comp else 0
            table = json.loads(game["coins_by_stars_json"] or "[0]")
            if stars > 0 and (game["reward_limit"] <= 0 or rewarded < game["reward_limit"]):
                coins = int(table[min(stars, len(table) - 1)]) if table else 0
                pct = s["coin_pct"] if s["coin_pct"] is not None else 100
                if pct != 100 and coins > 0:   # 한 단계 쉽게/어렵게 코인 보정
                    coins = max(1, int(round(coins * pct / 100)))
            elif stars > 0:
                coin_note = "이 미션의 코인 보상 횟수를 모두 사용했어요. 기록은 저장돼요!"
            prev_best_stars = comp["best_stars"] if comp else 0
            star_gain = max(0, stars - prev_best_stars)
            was_complete = bool(comp and comp["completed"])
            if comp:
                c.execute(
                    "UPDATE completions SET best_score=MAX(best_score,?), best_stars=MAX(best_stars,?), plays=plays+1,"
                    " rewarded_plays=rewarded_plays+?, coins_total=coins_total+?, completed=MAX(completed,?),"
                    " first_completed_at=COALESCE(first_completed_at, CASE WHEN ? THEN ? END), last_at=? "
                    "WHERE student_id=? AND game_id=?",
                    (score, stars, 1 if coins > 0 else 0, coins, 1 if completed_now else 0,
                     1 if completed_now else 0, now, now, s["student_id"], game["id"]),
                )
            else:
                c.execute(
                    "INSERT INTO completions(student_id,game_id,best_score,best_stars,plays,rewarded_plays,coins_total,completed,first_completed_at,last_at)"
                    " VALUES(?,?,?,?,1,?,?,?,?,?)",
                    (s["student_id"], game["id"], score, stars, 1 if coins > 0 else 0, coins,
                     1 if completed_now else 0, now if completed_now else None, now),
                )
            if coins:
                c.execute("INSERT INTO coin_ledger(student_id,delta,kind,ref,created_at) VALUES(?,?,?,?,?)",
                          (s["student_id"], coins, "game", f"{game['id']}:{sid}", now))
            c.execute("UPDATE students SET coins_earned=coins_earned+?, stars=stars+? WHERE id=?",
                      (coins, star_gain, s["student_id"]))
            # v4.5.0 산타 출동: 기본 코인에만 올림(기본 × (배수 − 1)), 플레이 시작 또는 제출 시각(서버)이 출동 시간 안이면
            if coins:
                from . import santa
                santa_bonus = santa.apply(c, "game", s["student_id"], coins, f"game:{sid}", (s["started_at"], now), game["name"])
            # v4.8.0 협찬 아이템: 미션 성공 때 확률로 최대 1개(코인·별·랭킹과 무관, 같은 트랜잭션 → 재전송해도 1번)
            if completed_now and stars > 0:
                from . import sponsor_items
                item_drop = sponsor_items.roll_drop(c, s["student_id"], f"game:{sid}", now)
            # 전체 미션 완료 보너스: 관리자가 설정했을 때만 1회
            bonus_amt = int(db.get_setting("all_complete_bonus", 0) or 0)
            if completed_now and not was_complete and bonus_amt > 0:
                ids = mission_ids(c)
                if ids:
                    marks = ",".join("?" * len(ids))
                    n = c.execute(f"SELECT COUNT(*) FROM completions WHERE student_id=? AND completed=1 AND game_id IN ({marks})",
                                  [s["student_id"]] + ids).fetchone()[0]
                    got = c.execute("SELECT COUNT(*) FROM coin_ledger WHERE student_id=? AND kind='bonus' AND ref='all_complete'",
                                    (s["student_id"],)).fetchone()[0]
                    if n == len(ids) and not got:
                        bonus = bonus_amt
                        c.execute("INSERT INTO coin_ledger(student_id,delta,kind,ref,created_at) VALUES(?,?,'bonus','all_complete',?)",
                                  (s["student_id"], bonus, now))
                        c.execute("UPDATE students SET coins_earned=coins_earned+? WHERE id=?", (bonus, s["student_id"]))
        unit = mod["manifest"].get("score_unit", "점")
        resp = {
            "ok": True,
            "preview": bool(s["preview"]),
            "result": {"score": score, "score_text": f"{score}{unit}", "stars": stars, "coins": coins + bonus + santa_bonus,
                       "coin_note": coin_note if not bonus else f"전체 미션 완료 보너스 {bonus}코인 포함!",
                       "completed": completed_now},
        }
        if item_drop:
            resp["result"]["item"] = item_drop
        if santa_bonus:   # "기본 30 + 산타 보너스 30 = 60코인"
            note = f"기본 {coins} + 산타 보너스 {santa_bonus} = {coins + santa_bonus}코인"
            resp["result"]["coin_note"] = note + (f" · 전체 미션 완료 보너스 {bonus}코인 포함!" if bonus else "")
            resp["result"]["santa"] = {"base": coins, "bonus": santa_bonus}
        # 화면 표시용 요약도 같은 트랜잭션 안에서 계산해 저장한다(재전송 시 같은 응답, 중복 지급 없음).
        if s["student_id"] is not None and not s["preview"]:
            st = c.execute("SELECT * FROM students WHERE id=?", (s["student_id"],)).fetchone()
            prog = progress(s["student_id"])
            resp["me"] = student_summary(st)
            resp["progress"] = {k: prog[k] for k in ("total", "completed", "remaining", "rate")}
            resp["all_complete"] = prog["all_complete"]
            resp["next_hint"] = next_hint(s["student_id"])
            from . import rank_groups
            ru = rank_groups.rank_up(rank_before, rank_groups.position(s["student_id"], c))
            if ru:
                resp["rank_up"] = ru
        else:
            resp["preview_note"] = "관리자 테스트 플레이 결과는 기록·보상에 반영되지 않습니다."
        c.execute(
            "UPDATE play_sessions SET status='completed', ended_at=?, active_sec=?, result_json=?, score=?, stars=?, coins=?,"
            " paused_at=NULL, response_json=? WHERE id=?",
            (now, active, json.dumps(clean), score, stars, coins + bonus + santa_bonus, json.dumps(resp, ensure_ascii=False), sid),
        )
    return resp, 200


def touch_session(sid):
    with db.tx() as c:
        c.execute("UPDATE play_sessions SET last_seen=? WHERE id=? AND status IN ('active','paused')", (time.time(), sid))


def difficulty_for(student):
    from . import levels
    return levels.level_for_student(student)


def has_student_records():
    return db.q1("SELECT COUNT(*) AS c FROM play_sessions WHERE preview=0 AND status='completed'")["c"] > 0
