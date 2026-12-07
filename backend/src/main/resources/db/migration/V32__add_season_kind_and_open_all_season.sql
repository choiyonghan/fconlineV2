-- "전체" 시즌 칩을 "프리시즌만 뺀 모든 시즌"으로, 시즌이 바뀌어도 고정되게 바꾼다(사용자 요청).
--
-- V29의 전체는 [2020-01-01, 2026-11-05] 고정 범위였다 → 시즌3(11/12~)가 빠져 있고, 프리시즌
-- (11/6~11/11)이 시즌2와 시즌3 사이에 끼어 있어 "범위 하나"로는 시즌3까지 넣으면서 프리시즌만
-- 빼는 게 불가능하다. 그래서 시즌에 종류(kind)를 붙인다:
--   REGULAR   = 일반 시즌(시즌1/2/3…)
--   PRESEASON = 프리시즌 — "전체" 집계에서 빠진다
--   ALL       = "전체" — end_date NULL(끝 없음)이라 앞으로 생길 시즌도 자동으로 포함된다
--
-- 코드 쪽 규칙:
--   - 진행 중인 시즌(SeasonRepository.findCurrent / Season.isCurrent)은 ALL을 제외하고 판정한다
--     → "오늘 기준 진행 중인 시즌이 정확히 1개" 불변식은 ALL을 뺀 시즌들에 대해 유지된다.
--   - 프리시즌 구간 제외는 MatchDetailRepositoryImpl.baseWhere가 한다(그쪽 주석 참고).
--   - 전체 스트릭은 동기화 때 진행 중인 시즌과 함께 재계산된다(MatchSyncFacade).
-- 앞으로 새 프리시즌을 열 때는 kind = 'PRESEASON'으로 넣기만 하면 전체에서 자동으로 빠진다.

ALTER TABLE seasons ADD COLUMN kind VARCHAR(20) NOT NULL DEFAULT 'REGULAR';
ALTER TABLE seasons ADD CONSTRAINT ck_seasons_kind CHECK (kind IN ('REGULAR', 'PRESEASON', 'ALL'));

UPDATE seasons SET kind = 'PRESEASON' WHERE name = '프리시즌';
UPDATE seasons SET kind = 'ALL', end_date = NULL WHERE name = '전체';

-- 전체 스트릭 재계산(V29와 같은 재생 로직, 프리시즌 구간만 추가로 제외).
-- V29 때 계산된 행은 시즌3 경기가 빠져 있으므로 전부 지우고 새로 채운다.
DO $$
DECLARE
    sa_id    bigint;
    sa_from  timestamptz;
    grp      record;
    mr       record;
    v_cur_w  integer; v_cur_l  integer; v_cur_wl integer; v_cur_ub integer;
    v_max_w  integer; v_max_l  integer; v_max_wl integer; v_max_ub integer;
    v_rows   integer := 0;
BEGIN
    SELECT id, (start_date::timestamp AT TIME ZONE 'Asia/Seoul')
      INTO sa_id, sa_from
      FROM seasons
     WHERE kind = 'ALL';

    IF sa_id IS NULL THEN
        RAISE NOTICE '"전체" 시즌이 없어 스트릭 재계산을 건너뜁니다.';
        RETURN;
    END IF;

    DELETE FROM opponent_streaks WHERE season_id = sa_id;

    CREATE TEMP TABLE tmp_all_season_matches ON COMMIT DROP AS
    SELECT md.ouid, md.opponent_ouid, m.match_type, m.match_date, md.match_id, md.match_result
      FROM match_details md
      JOIN matches m ON m.match_id = md.match_id
     WHERE md.ouid IN (SELECT ouid FROM tracked_users)
       AND md.opponent_ouid IS NOT NULL
       AND m.match_date >= sa_from
       AND (m.match_type <> 40 OR md.match_end_type = 0)
       AND NOT EXISTS (
           SELECT 1 FROM seasons p
            WHERE p.kind = 'PRESEASON'
              AND m.match_date >= (p.start_date::timestamp AT TIME ZONE 'Asia/Seoul')
              AND (p.end_date IS NULL
                   OR m.match_date < ((p.end_date + 1)::timestamp AT TIME ZONE 'Asia/Seoul')));

    FOR grp IN
        SELECT DISTINCT ouid, opponent_ouid, match_type FROM tmp_all_season_matches
    LOOP
        v_cur_w := 0; v_cur_l := 0; v_cur_wl := 0; v_cur_ub := 0;
        v_max_w := 0; v_max_l := 0; v_max_wl := 0; v_max_ub := 0;

        FOR mr IN
            SELECT match_result
              FROM tmp_all_season_matches
             WHERE ouid = grp.ouid
               AND opponent_ouid = grp.opponent_ouid
               AND match_type = grp.match_type
             ORDER BY match_date, match_id
        LOOP
            IF mr.match_result = '승' THEN
                v_cur_w  := v_cur_w + 1;
                v_cur_ub := v_cur_ub + 1;
                v_cur_l  := 0;
                v_cur_wl := 0;
                v_max_w  := greatest(v_max_w, v_cur_w);
                v_max_ub := greatest(v_max_ub, v_cur_ub);
            ELSIF mr.match_result = '패' THEN
                v_cur_l  := v_cur_l + 1;
                v_cur_wl := v_cur_wl + 1;
                v_cur_w  := 0;
                v_cur_ub := 0;
                v_max_l  := greatest(v_max_l, v_cur_l);
                v_max_wl := greatest(v_max_wl, v_cur_wl);
            ELSE  -- '무'
                v_cur_ub := v_cur_ub + 1;
                v_cur_wl := v_cur_wl + 1;
                v_cur_w  := 0;
                v_cur_l  := 0;
                v_max_ub := greatest(v_max_ub, v_cur_ub);
                v_max_wl := greatest(v_max_wl, v_cur_wl);
            END IF;
        END LOOP;

        INSERT INTO opponent_streaks (
            ouid, opponent_ouid, match_type, season_id,
            cur_win, cur_lose, cur_winless, cur_unbeaten,
            max_win, max_lose, max_winless, max_unbeaten, updated_at)
        VALUES (grp.ouid, grp.opponent_ouid, grp.match_type, sa_id,
            v_cur_w, v_cur_l, v_cur_wl, v_cur_ub,
            v_max_w, v_max_l, v_max_wl, v_max_ub, now());

        v_rows := v_rows + 1;
    END LOOP;

    RAISE NOTICE '전체 시즌 스트릭 재계산 완료: %건', v_rows;
END $$;

-- 검증(깨지면 트랜잭션 전체 롤백)
DO $$
DECLARE
    v_count integer;
    v_name  text;
BEGIN
    IF (SELECT count(*) FROM seasons WHERE kind = 'ALL') > 1 THEN
        RAISE EXCEPTION '"전체"(kind=ALL) 시즌이 2개 이상이다';
    END IF;

    -- 시즌은 운영 DB 시드 데이터라 새 스키마엔 행이 없다 → 그때는 아래 검증을 건너뛴다
    IF NOT EXISTS (SELECT 1 FROM seasons WHERE name = '시즌3') THEN
        RETURN;
    END IF;

    -- ALL을 뺀 진행 중인 시즌은 오늘(2026-12-07) 기준 시즌3 하나뿐이어야 한다(SeasonRepository.findCurrent)
    SELECT count(*), min(name) INTO v_count, v_name
    FROM seasons
    WHERE kind <> 'ALL'
      AND start_date <= DATE '2026-12-07'
      AND (end_date IS NULL OR end_date >= DATE '2026-12-07');

    IF v_count <> 1 OR v_name <> '시즌3' THEN
        RAISE EXCEPTION '2026-12-07 기준 진행 중인 시즌이 %개(%)다 — 시즌3 하나여야 한다', v_count, v_name;
    END IF;

    IF (SELECT kind FROM seasons WHERE name = '프리시즌') IS DISTINCT FROM 'PRESEASON' THEN
        RAISE EXCEPTION '프리시즌의 kind가 PRESEASON이 아니다';
    END IF;
END $$;
