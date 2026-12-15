package edu.campus.navigator.domain;

import com.fasterxml.jackson.annotation.JsonIgnore;
import jakarta.persistence.*;

/**
 * The real footprint of a building (from OpenStreetMap, or drawn by an admin): its outline in plan metres,
 * how tall it is and how many floors it has. Used to draw exact buildings in 2D and 3D, and to know which
 * building a place or room is inside.
 */
@Entity
@Table(name = "building_shape", indexes = @Index(columnList = "institutionId"))
public class BuildingShape {
    @Id @Column(length = 64) public String id;
    @JsonIgnore @Column(length = 64) public String institutionId;
    /** Empty for unnamed buildings (still drawn, but not a destination). */
    public String name;
    /** The place for this building, if it has one (named buildings). */
    @Column(length = 64) public String poiId;
    /** JSON: a list of rings, each a list of [x, y] in plan metres (x east, y south). */
    @Lob @Column(columnDefinition = "CLOB") public String outline;
    public Integer levels;
    public double height;
    public double minHeight;
    /** Where the height came from: "osm" (measured), "levels" (floors × 3.2 m) or "estimate" (no data). */
    @Column(length = 10) public String heightSource;
    /** OpenStreetMap's building type: university, dormitory, yes… */
    @Column(length = 40) public String kind;
    /** Whether at least one real entrance is mapped (otherwise routes end at the side nearest a path). */
    public boolean entrancesMapped;
}
