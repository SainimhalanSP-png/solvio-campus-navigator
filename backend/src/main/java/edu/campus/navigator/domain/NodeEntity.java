package edu.campus.navigator.domain;

import com.fasterxml.jackson.annotation.JsonIgnore;
import edu.campus.navigator.domain.Enums.NodeKind;
import jakarta.persistence.*;

/** A point in the navigation graph. Serialised as-is to the app (fields match NavNode.fromJson). */
@Entity
@Table(name = "nav_node", indexes = @Index(columnList = "institutionId"))
public class NodeEntity {
    @Id @Column(length = 64) public String id;
    @JsonIgnore @Column(length = 64) public String institutionId;
    public String label;
    public String building;
    public int floor;
    public double x;   // meters, plan coordinates
    public double y;
    @Enumerated(EnumType.STRING) public NodeKind kind = NodeKind.place;
    /** Digital-twin maintenance flag (e.g. "Elevator under service until 4 PM"). */
    public String maintenanceNote;

    public NodeEntity() {}

    public NodeEntity(String institutionId, String id, String label, String building, int floor, double x, double y, NodeKind kind) {
        this.institutionId = institutionId; this.id = id; this.label = label; this.building = building; this.floor = floor;
        this.x = x; this.y = y; this.kind = kind;
    }
}
