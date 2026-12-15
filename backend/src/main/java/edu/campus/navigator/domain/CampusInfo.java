package edu.campus.navigator.domain;

import jakarta.persistence.*;
import java.time.Instant;
import java.util.ArrayList;
import java.util.List;

/** QR checkpoints, presence counts, transport and safety tables. */
public final class CampusInfo {
    private CampusInfo() {}

    /**
     * A printed QR code fixed at a known spot. Scanning it sets "I am here" with exact accuracy.
     * QR payload: {@code solvio://checkpoint/<code>}.
     */
    @Entity @Table(name = "checkpoint", indexes = @Index(columnList = "code", unique = true))
    public static class Checkpoint extends BaseEntity {
        public String code;
        public String nodeId;
        public String label;
        /** Compass bearing the sign's printed face points towards (0 = north, 90 = east), for camera
         *  navigation: one scan then fixes both position and direction. Null until an admin sets it. */
        public Double facing;
    }

    /** Anonymous presence ping (no user id stored) — feeds the crowd heatmap. */
    @Entity @Table(name = "presence_ping", indexes = @Index(columnList = "institutionId,createdAt"))
    public static class PresencePing extends BaseEntity {
        public String nodeId;
        public String building;
    }

    @Entity @Table(name = "transport_route", indexes = @Index(columnList = "institutionId"))
    public static class TransportRoute extends BaseEntity {
        public String name;
        public String color;
        @Column(length = 400) public String description;
        /** Ordered stops: "stopName|minutesFromStart" (stopName may equal a POI name on campus). */
        @ElementCollection(fetch = FetchType.EAGER) @OrderColumn public List<String> stops = new ArrayList<>();
        /** Departure times from the first stop, "HH:mm", institution timezone. */
        @ElementCollection(fetch = FetchType.EAGER) @OrderColumn public List<String> departures = new ArrayList<>();
        /** Days it runs: "1,2,3,4,5,6". */
        public String days = "1,2,3,4,5";
        public String campusStopPoiId;
    }

    @Entity @Table(name = "transport_notice", indexes = @Index(columnList = "institutionId"))
    public static class TransportNotice extends BaseEntity {
        public String routeId;
        @Column(length = 600) public String message;
        public Instant expiresAt;
    }

    @Entity @Table(name = "emergency_contact", indexes = @Index(columnList = "institutionId"))
    public static class EmergencyContact extends BaseEntity {
        public String name;
        public String phone;
        public String description;
        public int sortOrder;
        public String poiId;
    }

    @Entity @Table(name = "safety_alert", indexes = @Index(columnList = "institutionId"))
    public static class SafetyAlert extends BaseEntity {
        public String title;
        @Column(length = 1500) public String body;
        public String severity;   // info | warning | critical
        public Instant expiresAt;
        public String createdBy;
    }
}
