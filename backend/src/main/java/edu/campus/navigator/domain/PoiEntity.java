package edu.campus.navigator.domain;

import com.fasterxml.jackson.annotation.JsonIgnore;
import edu.campus.navigator.domain.Enums.PoiCategory;
import jakarta.persistence.*;
import java.util.ArrayList;
import java.util.List;

@Entity
@Table(name = "poi", indexes = @Index(columnList = "institutionId"))
public class PoiEntity {
    @Id @Column(length = 64) public String id;
    @JsonIgnore @Column(length = 64) public String institutionId;
    public String name;
    @Enumerated(EnumType.STRING) public PoiCategory category = PoiCategory.amenity;
    public String building;
    /** Short building code students actually type, e.g. "SCI" or "B2". */
    public String buildingCode;
    public int floor;
    public String roomNumber;
    public String nodeId;
    public boolean wheelchairAccessible = true;
    /** Accessible entrance / accessible restroom flags for the accessibility filters. */
    public boolean accessibleEntrance = false;
    public boolean accessibleRestroom = false;
    /** Rooms that can be booked/used as free study space when no class is scheduled there. */
    public boolean bookableRoom = false;
    public Integer capacity;
    public String openingHours;
    @Column(length = 500) public String description;
    public String maintenanceNote;
    @ElementCollection(fetch = FetchType.EAGER) public List<String> keywords = new ArrayList<>();

    public PoiEntity() {}

    public PoiEntity(String institutionId, String id, String name, PoiCategory category, String building, String buildingCode,
                     int floor, String roomNumber, String nodeId, List<String> keywords) {
        this.institutionId = institutionId; this.id = id; this.name = name; this.category = category; this.building = building;
        this.buildingCode = buildingCode; this.floor = floor; this.roomNumber = roomNumber; this.nodeId = nodeId;
        this.keywords = new ArrayList<>(keywords);
    }

    public PoiEntity accessible(boolean entrance, boolean restroom) {
        this.accessibleEntrance = entrance; this.accessibleRestroom = restroom; return this;
    }

    public PoiEntity room(int capacity) { this.bookableRoom = true; this.capacity = capacity; return this; }

    public PoiEntity hours(String hours) { this.openingHours = hours; return this; }

    public PoiEntity notAccessible() { this.wheelchairAccessible = false; return this; }
}
