package edu.campus.navigator.domain;

import jakarta.persistence.*;
import java.time.LocalDate;

/**
 * Academics a personal-account user keeps for themselves: their own courses, marks, attendance counts and
 * weekly classes. Entirely separate from institution academics (different tables, owner-only, and only
 * reachable through /api/v1/personal by accounts with the personal role).
 */
public final class SelfStudy {
    private SelfStudy() {}

    @Entity @Table(name = "self_course", indexes = @Index(columnList = "ownerId"))
    public static class SelfCourse extends BaseEntity {
        public String ownerId;
        /** Free text the user groups by, e.g. "Semester 3" or "Fall 2026". */
        public String termName;
        /** Order of terms for CGPA and charts (1, 2, 3…). */
        public int termOrder = 1;
        public String code;
        public String name;
        public double credits = 3;
        public String teacher;
        public String room;
        public String color;
        /** Classes attended / held before day-by-day logging (typed in once). Daily entries add to these. */
        public int attended;
        public int held;
        /** Classes still to come this term (optional, for "how many can I miss"). */
        public Integer remaining;
        /** A final letter grade the user already knows, overriding the computed one (e.g. past terms). */
        public String finalGrade;
        @Column(length = 1000) public String notes;
    }

    @Entity @Table(name = "self_assessment", indexes = {@Index(columnList = "ownerId"), @Index(columnList = "courseId")})
    public static class SelfAssessment extends BaseEntity {
        public String ownerId;
        public String courseId;
        public String name;
        public double maxMarks = 100;
        /** Share of the course grade, in percent. */
        public double weight;
        /** Null until the mark is known. */
        public Double score;
        public LocalDate dueDate;
        /** exam, quiz, assignment, project, lab or other. */
        public String type;
        /** For assignments and projects: handed in. */
        @Column(columnDefinition = "boolean default false not null") public boolean submitted;
    }

    @Entity @Table(name = "self_class", indexes = {@Index(columnList = "ownerId"), @Index(columnList = "courseId")})
    public static class SelfClass extends BaseEntity {
        public String ownerId;
        public String courseId;
        /** 1 = Monday … 7 = Sunday. */
        public int weekday;
        @Column(name = "start_time") public String startTime;
        @Column(name = "end_time") public String endTime;
        public String room;
        public String kind = "Lecture";
    }

    /**
     * Attendance for one course on one date: how many classes were held that day and how many the person
     * went to (a double lab counts 2). One row per course per date, so re-marking a day replaces it.
     */
    @Entity @Table(name = "self_attendance_day",
            indexes = {@Index(columnList = "ownerId"), @Index(columnList = "courseId")},
            uniqueConstraints = @UniqueConstraint(columnNames = {"courseId", "classDate"}))
    public static class SelfAttendanceDay extends BaseEntity {
        public String ownerId;
        public String courseId;
        public LocalDate classDate;
        public int held;
        public int attended;
    }

    /**
     * Everything else a personal account keeps: journal entries, expenses, goals, flashcards, practice
     * questions, library items, syllabus units and so on. [kind] says which; [data] holds that kind's
     * fields as a JSON object. Owner-only, like the rest of the personal side.
     */
    @Entity @Table(name = "personal_record", indexes = {@Index(columnList = "ownerId,kind"), @Index(columnList = "ownerId,refId"),
            @Index(columnList = "ownerId,kind,dayOn")})
    public static class PersonalRecord extends BaseEntity {
        public String ownerId;
        public String kind;
        @Column(length = 200) public String title;
        @Lob @Column(columnDefinition = "CLOB") public String data;
        @Column(length = 300) public String tags;
        /** Optional link to a course, deck, goal or other record. */
        public String refId;
        /** Optional date it is due (revision, deadline, milestone). */
        public java.time.Instant dueAt;
        public java.time.Instant updatedAt;
        /** Real, indexed columns copied out of [data] for the kinds that get reported on (see RecordSchemas):
         *  the day an expense, journal entry or time block belongs to, and its main number (amount, mood,
         *  score, minutes). Reports and date ranges query these instead of parsing JSON. */
        public java.time.LocalDate dayOn;
        public Double num;
        /** Which version of its kind's fields [data] follows, so the app can upgrade old items safely. */
        @Column(columnDefinition = "integer default 1 not null") public int schemaVersion = 1;
    }
}

