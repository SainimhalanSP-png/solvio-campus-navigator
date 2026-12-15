package edu.campus.navigator.domain;

import com.fasterxml.jackson.annotation.JsonIgnore;
import edu.campus.navigator.domain.Enums.NotificationKind;
import edu.campus.navigator.domain.Enums.Priority;
import jakarta.persistence.*;
import java.time.Instant;
import java.time.LocalDate;

/** Owner-only data: tasks, notes, files, study sessions, habits, places, inbox. */
public final class Personal {
    private Personal() {}

    @Entity @Table(name = "personal_task", indexes = @Index(columnList = "ownerId"))
    public static class PersonalTask extends BaseEntity {
        public String ownerId;
        public String title;
        @Column(length = 1000) public String notes;
        public Instant dueAt;
        @Enumerated(EnumType.STRING) public Priority priority = Priority.medium;
        public boolean done;
        public Instant doneAt;
        public String courseId;
    }

    @Entity @Table(name = "note_entry", indexes = @Index(columnList = "ownerId"))
    public static class NoteEntry extends BaseEntity {
        public String ownerId;
        public String courseId;
        public String title;
        @Lob public String body;
        public boolean pinned;
        public Instant updatedAt;
    }

    @Entity @Table(name = "stored_file", indexes = @Index(columnList = "ownerId"))
    public static class StoredFile extends BaseEntity {
        public String ownerId;
        public String courseId;
        public String fileName;
        public String contentType;
        public long sizeBytes;
        /** Group-shared files are readable by members of that group. */
        public String sharedGroupId;
        /** Files sent in a private chat are readable by the two people in it. */
        public String sharedThreadId;
        /** Sent straight into a chat (a photo or voice message): kept out of the person's file list. */
        public Boolean chatOnly;
        @JsonIgnore @Lob @Basic(fetch = FetchType.LAZY) public byte[] content;
        @Lob public String summary;
    }

    @Entity @Table(name = "study_session", indexes = @Index(columnList = "ownerId"))
    public static class StudySession extends BaseEntity {
        public String ownerId;
        public String courseId;
        public Instant startedAt;
        public int minutes;
        public String label;
    }

    @Entity @Table(name = "habit", indexes = @Index(columnList = "ownerId"))
    public static class Habit extends BaseEntity {
        public String ownerId;
        public String name;
        public String icon;
        public int targetPerWeek = 5;
        public boolean archived;
    }

    @Entity @Table(name = "habit_log", uniqueConstraints = @UniqueConstraint(columnNames = {"habitId", "day"}))
    public static class HabitLog extends BaseEntity {
        public String habitId;
        public String ownerId;
        @Column(name = "log_day") public LocalDate day;
    }

    /** Favourite places (poiId) — kind "favorite"; recently visited places — kind "recent". */
    @Entity @Table(name = "saved_place", indexes = @Index(columnList = "ownerId,kind"))
    public static class SavedPlace extends BaseEntity {
        public String ownerId;
        public String kind;
        public String poiId;
        public String label;
        public int visits;
        public Instant lastUsedAt;
    }

    @Entity @Table(name = "saved_route", indexes = @Index(columnList = "ownerId"))
    public static class SavedRoute extends BaseEntity {
        public String ownerId;
        public String name;
        public String fromNodeId;
        public String toPoiId;
        public String mode;
    }

    @Entity @Table(name = "search_history", indexes = @Index(columnList = "ownerId"))
    public static class SearchEntry extends BaseEntity {
        public String ownerId;
        public String query;
    }

    @Entity @Table(name = "inbox_notification", indexes = @Index(columnList = "userId,readAt"))
    public static class InboxNotification extends BaseEntity {
        public String userId;
        @Enumerated(EnumType.STRING) public NotificationKind kind;
        public String title;
        @Column(length = 1000) public String body;
        /** App deep link, e.g. "nav:poiId", "course:id", "post:id", "lostfound:id". */
        public String link;
        public Instant readAt;
    }
}
