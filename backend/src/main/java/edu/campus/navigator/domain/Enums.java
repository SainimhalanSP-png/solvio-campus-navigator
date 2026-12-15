package edu.campus.navigator.domain;

/**
 * Constant names intentionally match the Flutter enums (lowerCamelCase) so the
 * JSON round-trips without mapping.
 */
public final class Enums {
    private Enums() {}

    /** student/teacher/admin belong to an institution; personal is a private account with no institution. */
    public enum Role { student, teacher, admin, personal }

    public enum NodeKind { place, elevator, stairs, entrance, ramp }

    public enum EdgeType { corridor, stairs, elevator, ramp, outdoor }

    public enum PoiCategory {
        classroom, lab, block, food, restroom, atm, firstAid, library, printing, parking, busStop, amenity,
        water, studySpace, office, auditorium, sports, shop
    }

    public enum ReportKind { pathBlocked, elevatorBroken, crowded, full;

        public boolean affectsRouting() { return this == pathBlocked || this == elevatorBroken; }

        /** How long a report stays active without being resolved. */
        public java.time.Duration ttl() {
            return switch (this) {
                case pathBlocked -> java.time.Duration.ofHours(4);
                case elevatorBroken -> java.time.Duration.ofHours(8);
                case crowded, full -> java.time.Duration.ofMinutes(45);
            };
        }
    }

    /** Coursework a teacher publishes to a class. */
    public enum WorkType { assignment, project, exam, practical, quiz }

    public enum AssessmentKind { internal, external }

    public enum ChangeType { cancelled, roomChange, rescheduled, extra }

    public enum Priority { low, medium, high }

    public enum PostCategory { announcement, discussion, question, poll, event, notice }

    public enum PostStatus { published, hidden, removed }

    public enum LostFoundType { lost, found }

    public enum LostFoundStatus { open, claimed, resolved }

    public enum ClaimStatus { pending, approved, rejected }

    public enum GroupKind { course, department, project, club }

    public enum EventCategory { symposium, hackathon, workshop, club, lecture, cultural, sports, other }

    public enum NotificationKind {
        announcement, roomChange, cancellation, coursework, grade, attendance, community, lostFound, safety, system, message
    }
}
