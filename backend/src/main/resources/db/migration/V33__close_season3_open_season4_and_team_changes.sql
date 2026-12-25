-- 시즌3를 12/23로 닫고 12/24부터 "시즌4"를 연다 + 팀 변경 2건(사용자 확인, 2026-12-25).
--   - 내혀를가져가: 아스날(12/2~) → 12/22로 닫음, 12/23 하루만 "브라질", 12/24부터 "레알마드리드"
--   - 서울쥐:       리버풀(12/3~) → 12/23로 닫음, 12/24부터 "아스날"
--
-- 이 마이그레이션은 12/25에 들어간다 → 12/24~ 경기가 이미 동기화돼 시즌3 스트릭에 섞여 있다.
-- 진행 중인 시즌만 동기화 때 재계산되므로(MatchSyncFacade) 닫힌 시즌3는 여기서 직접 다시 계산한다
-- (V32와 같은 재생 로직, 범위만 시즌3). 시즌4 스트릭은 다음 동기화가 시즌 범위 전체로 채운다.
-- "전체"(kind=ALL)는 범위가 그대로라 손댈 필요 없다.

-- 1) 시즌3 닫기
UPDATE seasons
SET end_date = '2026-12-23'
WHERE name = '시즌3'
  AND end_date IS NULL;

-- 2) 시즌4 개방 (V25/V28/V30과 같은 이유로 시퀀스를 먼저 맞춘다)
SELECT setval(pg_get_serial_sequence('seasons', 'id'), COALESCE((SELECT max(id) FROM seasons), 1));

INSERT INTO seasons (name, start_date, end_date, kind) VALUES
    ('시즌4', '2026-12-24', NULL, 'REGULAR');

-- 3) 팀 변경: 내혀를가져가
UPDATE user_team_periods
SET end_date = '2026-12-22'
WHERE ouid = '4b3bb4908597dd3cedb84fd24f5bebd1'
  AND team_name = '아스날'
  AND start_date = '2026-12-02'
  AND end_date IS NULL;

INSERT INTO user_team_periods (ouid, team_name, start_date, end_date) VALUES
    ('4b3bb4908597dd3cedb84fd24f5bebd1', '브라질', '2026-12-23', '2026-12-23'),
    ('4b3bb4908597dd3cedb84fd24f5bebd1', '레알마드리드', '2026-12-24', NULL);

-- 4) 팀 변경: 서울쥐
UPDATE user_team_periods
SET end_date = '2026-12-23'
WHERE ouid = '1b8131906ebdd10fcb02b79367cc515a'
  AND team_name = '리버풀'
  AND start_date = '2026-12-03'
  AND end_date IS NULL;

INSERT INTO user_team_periods (ouid, team_name, start_date, end_date) VALUES
    ('1b8131906ebdd10fcb02b79367cc515a', '아스날', '2026-12-24', NULL);

-- 5) 시즌3 스트릭 재계산 (12/24~ 경기를 뺀다)
DO $$
DECLARE
    s3_id    bigint;
    s3_from  timestamptz;
    s3_to    timestamptz;
    grp      record;
    mr       record;
    v_cur_w  integer; v_cur_l  integer; v_cur_wl integer; v_cur_ub integer;
    v_max_w  integer; v_max_l  integer; v_max_wl integer; v_max_ub integer;
    v_rows   integer := 0;
BEGIN
    SELECT id,
           (start_date::timestamp AT TIME ZONE 'Asia/Seoul'),
           ((end_date + 1)::timestamp AT TIME ZONE 'Asia/Seoul')
      INTO s3_id, s3_from, s3_to
      FROM seasons
     WHERE name = '시즌3';

    IF s3_id IS NULL THEN
        RAISE NOTICE '시즌3가 없어 스트릭 재계산을 건너뜁니다.';
        RETURN;
    END IF;

    DELETE FROM opponent_streaks WHERE season_id = s3_id;

    CREATE TEMP TABLE tmp_season3_matches ON COMMIT DROP AS
    SELECT md.ouid, md.opponent_ouid, m.match_type, m.match_date, md.match_id, md.match_result
      FROM match_details md
      JOIN matches m ON m.match_id = md.match_id
     WHERE md.ouid IN (SELECT ouid FROM tracked_users)
       AND md.opponent_ouid IS NOT NULL
       AND m.match_date >= s3_from
       AND m.match_date < s3_to
       AND (m.match_type <> 40 OR md.match_end_type = 0);

    FOR grp IN
        SELECT DISTINCT ouid, opponent_ouid, match_type FROM tmp_season3_matches
    LOOP
        v_cur_w := 0; v_cur_l := 0; v_cur_wl := 0; v_cur_ub := 0;
        v_max_w := 0; v_max_l := 0; v_max_wl := 0; v_max_ub := 0;

        FOR mr IN
            SELECT match_result
              FROM tmp_season3_matches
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
        VALUES (grp.ouid, grp.opponent_ouid, grp.match_type, s3_id,
            v_cur_w, v_cur_l, v_cur_wl, v_cur_ub,
            v_max_w, v_max_l, v_max_wl, v_max_ub, now());

        v_rows := v_rows + 1;
    END LOOP;

    RAISE NOTICE '시즌3 스트릭 재계산 완료: %건', v_rows;
END $$;

-- 검증(깨지면 트랜잭션 전체 롤백)
DO $$
DECLARE
    v_ref     date;
    v_want    text;
    v_count   integer;
    v_name    text;
    v_ouid    text;
    v_open    integer;
    v_overlap integer;
BEGIN
    -- 시즌은 운영 DB 시드 데이터라 새 스키마엔 시즌3가 없다 → 그때는 시즌 검증을 건너뛴다
    IF EXISTS (SELECT 1 FROM seasons WHERE name = '시즌3') THEN
        FOR v_ref, v_want IN
            SELECT * FROM (VALUES (DATE '2026-12-23', '시즌3'), (DATE '2026-12-24', '시즌4')) AS t(ref, want)
        LOOP
            SELECT count(*), min(name) INTO v_count, v_name
            FROM seasons
            WHERE kind <> 'ALL'
              AND start_date <= v_ref
              AND (end_date IS NULL OR end_date >= v_ref);

            IF v_count <> 1 OR v_name <> v_want THEN
                RAISE EXCEPTION '% 기준 진행 중인 시즌이 %개(%)다 — "%" 하나여야 한다', v_ref, v_count, v_name, v_want;
            END IF;
        END LOOP;
    END IF;

    -- 팀 구간: 두 유저 모두 열린 구간이 정확히 1개, 최근 구간끼리 겹치지 않아야 한다.
    -- tracked_users에 없는(새 스키마) 유저면 INSERT가 FK로 이미 실패했을 것이다.
    FOREACH v_ouid IN ARRAY ARRAY['4b3bb4908597dd3cedb84fd24f5bebd1',
                                  '1b8131906ebdd10fcb02b79367cc515a']
    LOOP
        SELECT count(*) INTO v_open FROM user_team_periods WHERE ouid = v_ouid AND end_date IS NULL;
        IF v_open <> 1 THEN
            RAISE EXCEPTION 'ouid=%의 열린(end_date NULL) 팀 구간이 %개다 — 정확히 1개여야 한다', v_ouid, v_open;
        END IF;

        SELECT count(*) INTO v_overlap
        FROM user_team_periods a
        JOIN user_team_periods b ON a.ouid = b.ouid AND a.id < b.id
        WHERE a.ouid = v_ouid
          AND GREATEST(a.start_date, b.start_date) >= DATE '2026-12-02'  -- 이번에 건드린 구간만 본다
          AND a.start_date <= COALESCE(b.end_date, DATE '9999-12-31')
          AND b.start_date <= COALESCE(a.end_date, DATE '9999-12-31');
        IF v_overlap <> 0 THEN
            RAISE EXCEPTION 'ouid=%의 팀 구간이 %쌍 겹친다', v_ouid, v_overlap;
        END IF;
    END LOOP;
END $$;
