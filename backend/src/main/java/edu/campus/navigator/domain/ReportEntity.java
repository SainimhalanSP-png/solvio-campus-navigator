package edu.campus.navigator.domain;

import edu.campus.navigator.domain.Enums.ReportKind;
import jakarta.persistence.*;
import java.time.Instant;
import java.util.HashSet;
import java.util.Set;

/**
 * A crowd-sourced status report. Targets: an edge key ("a|b", ids sorted) for
 * pathBlocked, a node id for elevatorBroken, a POI id for crowded/full.
 * Reporter identity is stored for de-duplication/rate limiting and never sent to other users.
 */
@Entity
@Table(name = "community_report", indexes = @Index(columnList = "institutionId,resolved,expires_at"))
public class ReportEntity {
    @Id public String id;
    @Column(length = 64) public String institutionId;
    @Enumerated(EnumType.STRING) public ReportKind kind;
    public String targetId;
    @Column(length = 200) public String note;
    public Instant createdAt;
    public Instant expiresAt;
    public String reporterId;
    @ElementCollection(fetch = FetchType.EAGER) public Set<String> confirmedBy = new HashSet<>();
    @ElementCollection(fetch = FetchType.EAGER) public Set<String> resolvedBy = new HashSet<>();
    public boolean resolved;
    /** Bumped on every change so clients can discard stale updates. */
    public int version;

    public ReportEntity() {}
}
