package com.fconline.domain.match.vo;

import java.time.Instant;

/**
 * 경기 결과 한 건 + 상대 + 경기 시각 — 상대별 역대 최고 기록(기간 포함) 계산용 경량 프로젝션.
 * opponentNickname은 그 경기 당시 닉네임이다(닉변 시 최신 경기 것을 쓰면 된다).
 */
public record ChronologicalResult(String opponentOuid, String opponentNickname,
                                  MatchResult result, Instant matchDate) {
}
