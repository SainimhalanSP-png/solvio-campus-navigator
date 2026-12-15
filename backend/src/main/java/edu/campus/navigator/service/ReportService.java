package edu.campus.navigator.service;

import edu.campus.navigator.domain.Enums.NodeKind;
import edu.campus.navigator.domain.Enums.ReportKind;
import edu.campus.navigator.domain.ReportEntity;
import edu.campus.navigator.realtime.RealtimeHub;
import edu.campus.navigator.repo.Repositories.*;
import edu.campus.navigator.security.AuthUser;
import edu.campus.navigator.util.Http;
import java.time.Duration;
import java.time.Instant;
import java.time.temporal.ChronoUnit;
import java.util.ArrayDeque;
import java.util.Comparator;
import java.util.Deque;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.HttpStatus;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

/**
 * Live crowd-sourced reports. Reporter identity is kept server-side only (to de-duplicate votes and
 * rate-limit); other users only ever see counts. A report changes routing for everyone only after
 * {@code routingThreshold} distinct people confirm it — one tap must not close a corridor campus-wide.
 */
@Service
public class ReportService {
    /** Wire format; field names match the Flutter CommunityReport.fromJson(). */
    public record ReportDto(String id, ReportKind kind, String targetId, String note, Instant createdAt,
                            Instant expiresAt, int confirmations, boolean affectsRouting, int version, boolean mine) {}

    private final ReportRepo reports;
    private final NodeRepo nodes;
    private final EdgeRepo edges;
    private final PoiRepo pois;
    private final RealtimeHub hub;
    private final int routingThreshold;
    private final int rateLimit;
    private final Map<String, Deque<Instant>> recentActions = new ConcurrentHashMap<>();

    public ReportService(ReportRepo reports, NodeRepo nodes, EdgeRepo edges, PoiRepo pois, RealtimeHub hub,
                         @Value("${campus.reports.routing-confirmations}") int routingThreshold,
                         @Value("${campus.reports.rate-limit-per-10-min}") int rateLimit) {
        this.reports = reports; this.nodes = nodes; this.edges = edges; this.pois = pois; this.hub = hub;
        this.routingThreshold = routingThreshold; this.rateLimit = rateLimit;
    }

    public ReportDto dto(ReportEntity r, String viewerId) {
        return new ReportDto(r.id, r.kind, r.targetId, r.note, r.createdAt, r.expiresAt, r.confirmedBy.size(),
                r.kind.affectsRouting() && r.confirmedBy.size() >= routingThreshold, r.version,
                viewerId != null && viewerId.equals(r.reporterId));
    }

    @Transactional(readOnly = true)
    public List<ReportDto> active(AuthUser user) {
        return reports.findByInstitutionIdAndResolvedFalseAndExpiresAtAfter(user.institutionId(), Instant.now()).stream()
                .sorted(Comparator.comparing((ReportEntity r) -> r.createdAt).reversed())
                .map(r -> dto(r, user.id())).toList();
    }

    @Transactional
    public ReportDto create(AuthUser user, ReportKind kind, String targetId, String note) {
        if (kind == null || targetId == null || targetId.isBlank()) throw Http.bad("kind and targetId are required");
        validateTarget(user.institutionId(), kind, targetId);
        throttle(user.id());

        Instant now = Instant.now().truncatedTo(ChronoUnit.SECONDS);
        var existing = reports.findFirstByInstitutionIdAndKindAndTargetIdAndResolvedFalseAndExpiresAtAfter(
                user.institutionId(), kind, targetId, now);
        if (existing.isPresent()) {
            ReportEntity r = existing.get();
            if (r.confirmedBy.add(user.id())) touch(r);
            return dto(r, user.id());
        }
        ReportEntity r = new ReportEntity();
        r.id = UUID.randomUUID().toString();
        r.institutionId = user.institutionId();
        r.kind = kind;
        r.targetId = targetId;
        r.note = Http.clip(note, 120);
        r.createdAt = now;
        r.expiresAt = now.plus(kind.ttl());
        r.reporterId = user.id();
        r.confirmedBy.add(user.id());
        touch(r);
        return dto(r, user.id());
    }

    @Transactional
    public ReportDto confirm(AuthUser user, String id) {
        ReportEntity r = find(user, id);
        throttle(user.id());
        if (r.confirmedBy.add(user.id())) touch(r);
        return dto(r, user.id());
    }

    /** @return the updated report, or null if it is now resolved (removed). */
    @Transactional
    public ReportDto resolve(AuthUser user, String id) {
        ReportEntity r = find(user, id);
        r.resolvedBy.add(user.id());
        // The reporter, a teacher/admin, or two independent "it's fixed" votes clear it.
        if (user.id().equals(r.reporterId) || user.canModerate() || r.resolvedBy.size() >= 2) {
            r.resolved = true;
            r.version++;
            reports.save(r);
            String inst = r.institutionId;
            Tx.afterCommit(() -> hub.toInstitution(inst, "REMOVE", "reportId", r.id));
            return null;
        }
        touch(r);
        return dto(r, user.id());
    }

    @Scheduled(fixedDelay = 60_000)
    @Transactional
    public void sweepExpired() {
        for (ReportEntity r : reports.findByResolvedFalseAndExpiresAtBefore(Instant.now())) {
            r.resolved = true;
            reports.save(r);
            Tx.afterCommit(() -> hub.toInstitution(r.institutionId, "REMOVE", "reportId", r.id));
        }
    }

    private void touch(ReportEntity r) {
        r.version++;
        reports.save(r);
        ReportDto d = dto(r, null);
        Tx.afterCommit(() -> hub.toInstitution(r.institutionId, "UPSERT", "report", d));
    }

    private ReportEntity find(AuthUser user, String id) {
        return reports.findById(id)
                .filter(r -> r.institutionId.equals(user.institutionId()) && !r.resolved && r.expiresAt.isAfter(Instant.now()))
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND, "Report not found or expired"));
    }

    private void validateTarget(String inst, ReportKind kind, String target) {
        boolean ok = switch (kind) {
            case pathBlocked -> {
                String[] p = target.split("\\|");
                yield p.length == 2 && (edges.findByInstitutionIdAndFromIdAndToId(inst, p[0], p[1]).isPresent()
                        || edges.findByInstitutionIdAndFromIdAndToId(inst, p[1], p[0]).isPresent());
            }
            case elevatorBroken -> nodes.findById(target).filter(n -> n.kind == NodeKind.elevator && inst.equals(n.institutionId)).isPresent();
            case crowded, full -> pois.findById(target).filter(p -> inst.equals(p.institutionId)).isPresent();
        };
        if (!ok) throw Http.bad("Unknown target for " + kind + ": " + target);
    }

    private void throttle(String userId) {
        Deque<Instant> q = recentActions.computeIfAbsent(userId, k -> new ArrayDeque<>());
        synchronized (q) {
            Instant cutoff = Instant.now().minus(Duration.ofMinutes(10));
            while (!q.isEmpty() && q.peekFirst().isBefore(cutoff)) q.pollFirst();
            if (q.size() >= rateLimit) throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS, "Too many reports");
            q.addLast(Instant.now());
        }
    }
}
