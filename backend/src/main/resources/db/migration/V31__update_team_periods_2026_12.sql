-- 팀 변경 3건(사용자 확인). 기존 방식(V17~V27)대로 열려 있던 구간을 전날로 닫고 새 구간을 붙인다.
--   - 내눈을가져가: 10/19부터 "맨체스터유나이티드" (잉글랜드 8/31~ → 10/18로 닫음)
--   - 내혀를가져가: 12/2부터 "아스날"           (대한민국 11/5~ → 12/1로 닫음)
--   - 서울쥐:       11/18부터 "대한민국", 12/3부터 "리버풀" (레알마드리드 11/3~ → 11/17로 닫음)
--
-- 팀 이름 표기: 사용자는 "아스널"이라고 했지만 기존 행(서울쥐/지린성/프란체스co토티)이 전부 "아스날"이라
-- 팀 칩 표기를 맞추려고 "아스날"로 넣는다. 맨체스터유나이티드는 V18(서울쥐)과 같은 붙여쓰기.

-- 내눈을가져가
UPDATE user_team_periods
SET end_date = '2026-10-18'
WHERE ouid = '3187c800228a6e98e07fcd2a9cd97b93'
  AND team_name = '잉글랜드'
  AND start_date = '2026-08-31'
  AND end_date IS NULL;

INSERT INTO user_team_periods (ouid, team_name, start_date, end_date) VALUES
    ('3187c800228a6e98e07fcd2a9cd97b93', '맨체스터유나이티드', '2026-10-19', NULL);

-- 내혀를가져가
UPDATE user_team_periods
SET end_date = '2026-12-01'
WHERE ouid = '4b3bb4908597dd3cedb84fd24f5bebd1'
  AND team_name = '대한민국'
  AND start_date = '2026-11-05'
  AND end_date IS NULL;

INSERT INTO user_team_periods (ouid, team_name, start_date, end_date) VALUES
    ('4b3bb4908597dd3cedb84fd24f5bebd1', '아스날', '2026-12-02', NULL);

-- 서울쥐
UPDATE user_team_periods
SET end_date = '2026-11-17'
WHERE ouid = '1b8131906ebdd10fcb02b79367cc515a'
  AND team_name = '레알마드리드'
  AND start_date = '2026-11-03'
  AND end_date IS NULL;

INSERT INTO user_team_periods (ouid, team_name, start_date, end_date) VALUES
    ('1b8131906ebdd10fcb02b79367cc515a', '대한민국', '2026-11-18', '2026-12-02'),
    ('1b8131906ebdd10fcb02b79367cc515a', '리버풀', '2026-12-03', NULL);

-- 검증(깨지면 트랜잭션 전체 롤백): 세 유저 모두 열린 구간이 정확히 1개, 최근 구간끼리 겹치지 않아야 한다.
-- 위 UPDATE의 WHERE가 실제 DB와 안 맞아 0건이면(누가 직접 고쳐둔 경우) 열린 구간이 2개가 되어 여기서 걸린다.
DO $$
DECLARE
    v_ouid    text;
    v_open    integer;
    v_overlap integer;
BEGIN
    FOREACH v_ouid IN ARRAY ARRAY['3187c800228a6e98e07fcd2a9cd97b93',
                                  '4b3bb4908597dd3cedb84fd24f5bebd1',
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
          AND GREATEST(a.start_date, b.start_date) >= DATE '2026-10-19'  -- 이번에 건드린 구간만 본다
          AND a.start_date <= COALESCE(b.end_date, DATE '9999-12-31')
          AND b.start_date <= COALESCE(a.end_date, DATE '9999-12-31');
        IF v_overlap <> 0 THEN
            RAISE EXCEPTION 'ouid=%의 팀 구간이 %쌍 겹친다', v_ouid, v_overlap;
        END IF;
    END LOOP;
END $$;
