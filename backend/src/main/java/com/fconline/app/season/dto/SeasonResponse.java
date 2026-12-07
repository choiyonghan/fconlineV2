package com.fconline.app.season.dto;

import com.fconline.domain.season.Season;
import com.fconline.domain.season.SeasonKind;
import java.time.LocalDate;

public record SeasonResponse(Long id, String name, LocalDate startDate, LocalDate endDate, boolean current,
                             SeasonKind kind) {

    public static SeasonResponse from(Season season, LocalDate reference) {
        return new SeasonResponse(season.getId(), season.getName(), season.getStartDate(),
                season.getEndDate(), season.isCurrent(reference), season.getKind());
    }
}
