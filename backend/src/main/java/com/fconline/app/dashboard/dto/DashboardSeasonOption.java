package com.fconline.app.dashboard.dto;

import com.fconline.domain.season.SeasonKind;

/**
 * 대시보드("전체" 유저 칩) 시즌 칩 하나 — 스냅샷 파일이 실제로 만들어진 시즌만 담는다. 프론트는
 * 현재 시즌 스냅샷(data/dashboard-snapshot*.json)의 이 목록으로 시즌 칩을 그리고, 칩을 누르면
 * data/dashboard-snapshots/{custom|official}-season-{id}.json을 읽는다(백엔드 호출 없음).
 */
public record DashboardSeasonOption(Long id, String name, SeasonKind kind, boolean current) {
}
