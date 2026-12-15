package edu.campus.navigator.domain;

import edu.campus.navigator.domain.Enums.AssessmentKind;
import edu.campus.navigator.domain.Enums.ChangeType;
import edu.campus.navigator.domain.Enums.WorkType;
import jakarta.persistence.*;
import java.time.Instant;
import java.time.LocalDate;

/** Courses, timetable, attendance and assessment tables. */
public final class Academic {
    private Academic() {}

    @Entity @Table(name = "course", indexes = @Index(columnList = "institutionId"))
    public static class Course extends BaseEntity {
        public String code;
        public String name;
        public double credits;
        public String teacherId;
        public String department;
        /** Term label, e.g. "Spring 2026". The institution's currentTermName marks the running one. */
        public String term;
        /** 1-based semester number (for SGPA history and comparisons). */
        public int semesterNumber;
        public boolean lab;
        @Column(length = 600) public String description;
    }

    /** A student in a course. For finished terms the final letter grade lives here. */
    @Entity @Table(name = "enrollment", indexes = {@Index(columnList = "studentId"), @Index(columnList = "courseId")})
    public static class Enrollment extends BaseEntity {
        public String courseId;
        public String studentId;
        public String finalGrade;     // null while the course is running
        public Double finalPoints;
        public Double finalPercent;
    }

    /** A weekly recurring class. weekday: 1 = Monday … 7 = Sunday (Saturday/Sunday classes are fine). */
    @Entity @Table(name = "class_slot", indexes = @Index(columnList = "courseId"))
    public static class ClassSlot extends BaseEntity {
        public String courseId;
        public int weekday;
        public String start;       // "08:45" (24 h, institution timezone)
        @Column(name = "end_time") public String end;
        public String poiId;       // room
        public String kind;        // "Lecture", "Lab", "Tutorial"
    }

    /** One-off change to a single occurrence of a slot (or an extra class when slotId is null). */
    @Entity @Table(name = "schedule_change", indexes = @Index(columnList = "courseId,date"))
    public static class ScheduleChange extends BaseEntity {
        public String courseId;
        public String slotId;
        public LocalDate date;
        @Enumerated(EnumType.STRING) public ChangeType type;
        public String newPoiId;
        public String newStart;
        public String newEnd;
        @Column(length = 300) public String note;
        public String createdBy;
    }

    @Entity @Table(name = "attendance_record",
            uniqueConstraints = @UniqueConstraint(columnNames = {"slotId", "date", "studentId"}),
            indexes = {@Index(columnList = "studentId,courseId"), @Index(columnList = "courseId,date")})
    public static class AttendanceRecord extends BaseEntity {
        public String courseId;
        public String slotId;
        public LocalDate date;
        public String studentId;
        public boolean present;
        public String markedBy;
    }

    /** A graded component of a course: weight is its share (%) of the final mark. */
    @Entity @Table(name = "assessment", indexes = @Index(columnList = "courseId"))
    public static class Assessment extends BaseEntity {
        public String courseId;
        public String name;
        public double maxMarks;
        public double weight;
        @Enumerated(EnumType.STRING) public AssessmentKind kind = AssessmentKind.internal;
        public LocalDate date;
        public boolean published = true;
        public int sortOrder;
    }

    @Entity @Table(name = "mark_entry", uniqueConstraints = @UniqueConstraint(columnNames = {"assessmentId", "studentId"}),
            indexes = @Index(columnList = "studentId"))
    public static class MarkEntry extends BaseEntity {
        public String assessmentId;
        public String courseId;
        public String studentId;
        public double score;
        public String enteredBy;
        public Instant updatedAt;
    }

    /** Assignment / project / exam / practical / quiz a teacher publishes; shows in every enrolled student's planner. */
    @Entity @Table(name = "course_work", indexes = @Index(columnList = "courseId"))
    public static class CourseWork extends BaseEntity {
        public String courseId;
        @Enumerated(EnumType.STRING) public WorkType type;
        public String title;
        @Column(length = 1500) public String details;
        public Instant dueAt;
        public String poiId;          // exam hall / lab, so students can navigate there
        public String createdBy;
    }

    /** A student's own completion state for a piece of course work. */
    @Entity @Table(name = "work_state", uniqueConstraints = @UniqueConstraint(columnNames = {"workId", "studentId"}))
    public static class WorkState extends BaseEntity {
        public String workId;
        public String studentId;
        public boolean done;
        public Instant doneAt;
    }

    /** Course-level announcement from its teacher (institution-wide ones have courseId == null). */
    @Entity @Table(name = "announcement", indexes = @Index(columnList = "institutionId,courseId"))
    public static class Announcement extends BaseEntity {
        public String courseId;
        public String authorId;
        public String title;
        @Column(length = 2000) public String body;
        public boolean pinned;
    }
}
