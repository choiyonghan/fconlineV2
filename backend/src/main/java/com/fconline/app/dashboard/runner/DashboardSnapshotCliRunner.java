package com.fconline.app.dashboard.runner;

import com.fconline.app.dashboard.dto.DashboardSeasonOption;
import com.fconline.app.dashboard.dto.DashboardSnapshotFile;
import com.fconline.app.dashboard.facade.DashboardSnapshotBuilder;
import com.fconline.app.season.dto.SeasonResponse;
import com.fconline.domain.match.vo.MatchType;
import com.fconline.domain.shared.KstZone;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.LocalDate;
import java.util.List;
import java.util.Locale;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.ApplicationArguments;
import org.springframework.boot.ApplicationRunner;
import org.springframework.boot.SpringApplication;
import org.springframework.context.ApplicationContext;
import org.springframework.context.annotation.Profile;
import org.springframework.stereotype.Component;

/**
 * GitHub Actions cron 진입점(dashboard-snapshot.yml). InsightSnapshotCliRunner와 대등한 배치
 * 러너로, 매일 아침 그날의 매치 동기화 직후 실행되어 9명 트래커 유저의 요약 + AI 랭킹을
 * CUSTOM/OFFICIAL 두 스코프 각각 파일로 써낸다. 워크플로우가 파일들을 커밋·푸시하고,
 * 프론트(site-root/report.html)는 백엔드를 거치지 않고 raw.githubusercontent.com에서 직접 읽는다 —
 * DB에 별도 테이블을 두지 않고 리포지토리 자체를 캐시 저장소로 쓴다.
 *
 * 시즌별 스냅샷(요청, 2026-12-26): 이미 시작한 시즌마다
 * data/dashboard-snapshots/{custom|official}-season-{id}.json을 만든다. 현재 시즌은 기존 경로
 * (data/dashboard-snapshot.json · data/dashboard-snapshot-official.json)에도 그대로 써서 프론트의
 * 기본 진입 경로는 바뀌지 않는다.
 * - 현재 시즌 · "전체"(end_date 없음): 매일 다시 만든다.
 * - 종료된 시즌: 데이터가 더는 안 바뀌므로 파일이 없을 때만 만든다
 *   (Gemini 호출·배치 시간 절약).
 * 실행: java -jar app.jar --spring.profiles.active=dashboard-snapshot
 */
@Profile("dashboard-snapshot")
@Component
public class DashboardSnapshotCliRunner implements ApplicationRunner {

    private static final Logger log = LoggerFactory.getLogger(DashboardSnapshotCliRunner.class);

    private static final Path CUSTOM_OUTPUT_PATH = Path.of("data", "dashboard-snapshot.json");
    private static final Path OFFICIAL_OUTPUT_PATH = Path.of("data", "dashboard-snapshot-official.json");
    private static final Path PER_SEASON_DIR = Path.of("data", "dashboard-snapshots");

    private final DashboardSnapshotBuilder dashboardSnapshotBuilder;
    private final ObjectMapper objectMapper;
    private final ApplicationContext context;

    public DashboardSnapshotCliRunner(DashboardSnapshotBuilder dashboardSnapshotBuilder, ObjectMapper objectMapper,
                                       ApplicationContext context) {
        this.dashboardSnapshotBuilder = dashboardSnapshotBuilder;
        this.objectMapper = objectMapper;
        this.context = context;
    }

    @Override
    public void run(ApplicationArguments args) {
        final int exitCode = runAndCollectExitCode();
        System.exit(SpringApplication.exit(context, () -> exitCode));
    }

    /** 스코프·시즌을 각각 독립적으로 시도한다 — 하나가 실패해도 나머지 파일은 정상 갱신되게. */
    private int runAndCollectExitCode() {
        List<SeasonResponse> seasons;
        SeasonResponse current;
        try {
            seasons = dashboardSnapshotBuilder.listSnapshotSeasons();
            current = dashboardSnapshotBuilder.currentSeason();
        } catch (RuntimeException e) {
            log.error("시즌 목록 조회 실패", e);
            return 1;
        }
        List<DashboardSeasonOption> options = seasons.stream()
                .map(s -> new DashboardSeasonOption(s.id(), s.name(), s.kind(), s.id().equals(current.id())))
                .toList();
        LocalDate today = LocalDate.now(KstZone.ID);

        boolean allOk = true;
        for (MatchType matchType : List.of(MatchType.CUSTOM, MatchType.OFFICIAL)) {
            for (SeasonResponse season : seasons) {
                boolean isCurrent = season.id().equals(current.id());
                boolean ended = season.endDate() != null && season.endDate().isBefore(today);
                Path perSeasonPath = perSeasonPath(matchType, season.id());
                if (!isCurrent && ended && isUsableExisting(perSeasonPath)) {
                    log.info("종료된 시즌 스냅샷은 이미 있어 건너뜁니다: {}", perSeasonPath);
                    continue;
                }
                List<Path> outputs = isCurrent
                        ? List.of(perSeasonPath, matchType == MatchType.OFFICIAL ? OFFICIAL_OUTPUT_PATH : CUSTOM_OUTPUT_PATH)
                        : List.of(perSeasonPath);
                allOk &= buildAndWrite(matchType, season, options, outputs);
            }
        }
        return allOk ? 0 : 1;
    }

    private static Path perSeasonPath(MatchType matchType, Long seasonId) {
        return PER_SEASON_DIR.resolve(matchType.name().toLowerCase(Locale.ROOT) + "-season-" + seasonId + ".json");
    }

    /**
     * 읽을 수 있는 파일이 이미 있으면 재사용한다. AI 랭킹이 실패한(대체 랭킹) 파일이어도 다시 만들지
     * 않는다 — GitHub 시크릿에 GEMINI_API_KEY를 안 넣기로 해서(2026-12-26) 실패본까지 재생성하면
     * 매일 종료 시즌 전부를 헛되이 다시 돌리게 된다. 키를 넣은 뒤 다시 만들고 싶으면 파일을 지우면 된다.
     */
    private boolean isUsableExisting(Path path) {
        if (!Files.exists(path)) return false;
        try {
            objectMapper.readTree(path.toFile());
            return true;
        } catch (IOException e) {
            return false;
        }
    }

    private boolean buildAndWrite(MatchType matchType, SeasonResponse season, List<DashboardSeasonOption> options,
                                  List<Path> outputPaths) {
        try {
            DashboardSnapshotFile snapshot = dashboardSnapshotBuilder.build(matchType, season, options);
            for (Path outputPath : outputPaths) {
                Files.createDirectories(outputPath.getParent());
                objectMapper.writerWithDefaultPrettyPrinter().writeValue(outputPath.toFile(), snapshot);
            }
            log.info("대시보드 스냅샷 완료: matchType={}, season={}, 유저 {}명 → {} (aiRankingFailed={})",
                    matchType, season.name(), snapshot.users().size(), outputPaths, snapshot.aiRankingFailed());
            return true;
        } catch (IOException | RuntimeException e) {
            log.error("대시보드 스냅샷 생성 실패: matchType={}, season={}", matchType, season.name(), e);
            return false;
        }
    }
}
