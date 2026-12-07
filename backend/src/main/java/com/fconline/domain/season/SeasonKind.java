package com.fconline.domain.season;

/**
 * 시즌 종류(V32). "전체" 칩이 "프리시즌만 뺀 모든 시즌"을 보여줘야 해서 생겼다 — 이름 문자열 대신
 * 이 값으로 판정한다.
 */
public enum SeasonKind {
    /** 일반 시즌(시즌1/2/3…). */
    REGULAR,
    /** 프리시즌 — "전체" 집계에서 빠진다(MatchDetailRepositoryImpl.baseWhere). */
    PRESEASON,
    /** "전체" — end_date가 없어 앞으로 생길 시즌도 자동 포함. 진행 중인 시즌으로 판정하지 않는다. */
    ALL
}
