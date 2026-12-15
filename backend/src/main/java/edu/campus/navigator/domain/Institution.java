package edu.campus.navigator.domain;

import com.fasterxml.jackson.annotation.JsonIgnore;
import jakarta.persistence.*;
import java.time.Instant;
import java.time.LocalDate;
import java.util.UUID;

/**
 * A school, college or university using the app. Everything else is scoped to one institution, so a
 * single backend can serve any number of campuses anywhere in the world.
 */
@Entity
@Table(name = "institution")
public class Institution {
    @Id @Column(length = 64) public String id;
    public String name;
    public String shortName;
    public String city;
    public String country;
    /** State, province or region, for the country → region → institution picker. */
    public String region;
    /**
     * Email domains this institution's people sign in with, comma-separated (e.g. "uni.edu,student.uni.edu").
     * When set, students and teachers can only register and sign in with an address on one of them.
     */
    @Column(length = 300) public String emailDomains;
    /** "email" (institution email + password) or "memberId" (student / staff ID + password). */
    public String loginWith = "email";
    /**
     * True for the private one-person space behind a personal account. Never listed, never searchable;
     * it only carries that person's own time zone and grading settings.
     */
    @JsonIgnore @Column(columnDefinition = "boolean default false not null") public boolean personalSpace;
    /**
     * False for a real institution from the public catalogue (scripts/import_universities.py) that hasn't
     * been set up on Solvio yet: it's listed so students can find it, but nobody can sign in until an
     * administrator from that institution claims it and adds its people.
     */
    @Column(name = "on_quad", columnDefinition = "boolean default true not null") public boolean onSolvio = true; // column keeps its original name, so existing data stays
    @Column(length = 20) public String wikidataId;
    @Column(length = 2) public String iso2;
    @Column(length = 300) public String website;
    /** Main campus location (WGS84), from the catalogue or set by the admin. Centres the live map. */
    public Double latitude;
    public Double longitude;
    /** When the campus paths and places were last imported from OpenStreetMap. */
    public java.time.Instant mapImportedAt;
    /**
     * Whether the administrator has proved they run this institution (a DNS TXT record on its email domain
     * or a file on its official website). Until then only administrators can sign in.
     */
    @Column(columnDefinition = "boolean default true not null") public boolean verified = true;
    @JsonIgnore @Column(length = 64) public String verifyToken;
    /** university, college, school, institute… (what the institution calls itself). */
    @Column(length = 40) public String kind;
    @Column(length = 300) public String address;
    /** How people without a photo look: "generated" (a professional generated avatar) or "initials". Nobody can upload photos. */
    @Column(length = 20, columnDefinition = "varchar(20) default 'generated'") public String avatarStyle = "generated";
    /** IANA zone, e.g. "Europe/Berlin" — timetables and reminders are computed in this zone. */
    public String timezone = "UTC";
    public double attendanceTarget = 75.0;
    /** Grade scale, highest first: "A+:90:10,A:80:9,..." (letter:minPercent:points). */
    @Column(length = 600) public String gradeScale = DEFAULT_SCALE;
    public double maxGradePoints = 10;
    /** Credits a student needs to graduate (for the credit-completion meter). */
    public double degreeCredits = 160;
    public String currentTermName;
    public LocalDate termStart;
    public LocalDate termEnd;
    /** Plan extent in meters; the floor-plan SVGs' viewBox must match. */
    public double boundsMinX = -10, boundsMinY = -10, boundsMaxX = 150, boundsMaxY = 80;
    public boolean openStudentSignup = true;
    @JsonIgnore public String studentJoinCode;
    @JsonIgnore public String teacherJoinCode;
    public Instant createdAt;

    public static final String DEFAULT_SCALE = "A+:90:10,A:80:9,B+:70:8,B:60:7,C+:55:6,C:50:5,D:40:4,F:0:0";

    @PrePersist
    void pre() {
        if (id == null) id = UUID.randomUUID().toString();
        if (createdAt == null) createdAt = Instant.now();
    }
}
