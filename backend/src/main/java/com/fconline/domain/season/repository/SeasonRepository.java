package com.fconline.domain.season.repository;

import com.fconline.domain.season.Season;
import com.fconline.domain.season.SeasonKind;
import java.time.LocalDate;
import java.util.List;
import java.util.Optional;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

public interface SeasonRepository extends JpaRepository<Season, Long> {

    List<Season> findAllByOrderByStartDateDesc();

    List<Season> findByKind(SeasonKind kind);

    Optional<Season> findFirstByKind(SeasonKind kind);

    /** "전체"(ALL)는 끝이 없어 늘 오늘을 덮으므로 제외한다 — 안 빼면 진행 중인 시즌이 2개가 돼 조회가 터진다. */
    @Query("select s from Season s where s.kind <> com.fconline.domain.season.SeasonKind.ALL"
            + " and :reference >= s.startDate and (s.endDate is null or :reference <= s.endDate)")
    Optional<Season> findCurrent(@Param("reference") LocalDate reference);
}
