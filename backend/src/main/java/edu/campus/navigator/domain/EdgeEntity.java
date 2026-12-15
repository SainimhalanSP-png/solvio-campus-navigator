package edu.campus.navigator.domain;

import com.fasterxml.jackson.annotation.JsonIgnore;
import edu.campus.navigator.domain.Enums.EdgeType;
import jakarta.persistence.*;

/** One undirected edge (the app adds the reverse direction itself). */
@Entity
@Table(name = "nav_edge", indexes = @Index(columnList = "institutionId"))
public class EdgeEntity {
    @Id @GeneratedValue(strategy = GenerationType.IDENTITY) public Long id;
    @JsonIgnore @Column(length = 64) public String institutionId;
    public String fromId;
    public String toId;
    public double distanceMeters;
    @Enumerated(EnumType.STRING) public EdgeType type = EdgeType.corridor;
    public boolean wheelchairAccessible = true;
    /** A noticeable slope: avoided when the "avoid steep inclines" preference is on. */
    public boolean steep = false;
    /** Admin closure (e.g. construction). Community reports are separate, see ReportEntity. */
    public boolean blocked = false;

    public EdgeEntity() {}

    public EdgeEntity(String institutionId, String fromId, String toId, double distanceMeters, EdgeType type, boolean accessible) {
        this.institutionId = institutionId;
        this.fromId = fromId; this.toId = toId; this.distanceMeters = distanceMeters;
        this.type = type; this.wheelchairAccessible = accessible;
    }

    public EdgeEntity steep() { this.steep = true; return this; }
}
