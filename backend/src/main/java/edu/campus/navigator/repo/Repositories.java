package edu.campus.navigator.repo;

import edu.campus.navigator.domain.*;
import edu.campus.navigator.domain.Academic.*;
import edu.campus.navigator.domain.CampusInfo.*;
import edu.campus.navigator.domain.Community.*;
import edu.campus.navigator.domain.Enums.*;
import edu.campus.navigator.domain.Personal.*;
import java.time.Instant;
import java.time.LocalDate;
import java.util.Collection;
import java.util.List;
import java.util.Optional;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

public final class Repositories {
    private Repositories() {}

    // ---- Identity -------------------------------------------------------------
    public interface PushDeviceRepo extends JpaRepository<PushDevice, String> {
        List<PushDevice> findByUserIdIn(Collection<String> userIds);
        List<PushDevice> findByEndpoint(String endpoint);
        List<PushDevice> findByUserId(String userId);
    }

    public interface AdminAuditRepo extends JpaRepository<AdminAudit, String> {
        List<AdminAudit> findByInstitutionIdOrderByCreatedAtDesc(String institutionId, Pageable page);
    }

    public interface InstitutionRepo extends JpaRepository<Institution, String> {
        List<Institution> findByNameContainingIgnoreCaseOrCityContainingIgnoreCaseOrderByName(String name, String city);
        List<Institution> findByPersonalSpaceFalseOrderByName();
        Optional<Institution> findFirstByName(String name);

        @Query("select i from Institution i where i.personalSpace = false and (lower(i.name) like :q or lower(coalesce(i.city, '')) like :q) order by i.onSolvio desc, i.name")
        List<Institution> search(@Param("q") String likePattern, Pageable page);

        @Query("select i from Institution i where i.personalSpace = false and lower(coalesce(i.country, '')) = :country and lower(coalesce(i.region, '')) = :region and lower(i.name) like :q order by i.onSolvio desc, i.name")
        List<Institution> inRegion(@Param("country") String country, @Param("region") String region, @Param("q") String likePattern, Pageable page);

        @Query("select i from Institution i where i.personalSpace = false and lower(coalesce(i.country, '')) = :country and lower(i.name) like :q order by i.onSolvio desc, i.name")
        List<Institution> inCountry(@Param("country") String country, @Param("q") String likePattern, Pageable page);

        @Query("select coalesce(i.country, ''), coalesce(i.region, ''), count(i), sum(case when i.onSolvio = true then 1 else 0 end) from Institution i where i.personalSpace = false group by coalesce(i.country, ''), coalesce(i.region, '')")
        List<Object[]> directoryCounts();

        @Query("select i.wikidataId from Institution i where i.wikidataId is not null")
        List<String> catalogIds();

        @Query("select concat(lower(coalesce(i.country, '')), '|', lower(i.name)) from Institution i where i.personalSpace = false")
        List<String> nameKeys();
    }

    public interface UserPhotoRepo extends JpaRepository<UserPhoto, String> {}

    public interface UserRepo extends JpaRepository<UserAccount, String> {
        Optional<UserAccount> findByInstitutionIdAndEmailIgnoreCase(String institutionId, String email);
        List<UserAccount> findByEmailIgnoreCase(String email);
        List<UserAccount> findByInstitutionIdAndRole(String institutionId, Role role);
        List<UserAccount> findByInstitutionIdAndRoleAndDepartment(String institutionId, Role role, String department);
        long countByInstitutionId(String institutionId);
        Optional<UserAccount> findByCalendarToken(String calendarToken);
        Optional<UserAccount> findByInstitutionIdAndMemberNumberIgnoreCase(String institutionId, String memberNumber);
        Optional<UserAccount> findFirstByRoleAndEmailIgnoreCase(Role role, String email);
    }

    // ---- Personal-account academics -----------------------------------------
    public interface SelfCourseRepo extends JpaRepository<edu.campus.navigator.domain.SelfStudy.SelfCourse, String> {
        List<edu.campus.navigator.domain.SelfStudy.SelfCourse> findByOwnerIdOrderByTermOrderAscNameAsc(String ownerId);
    }

    public interface SelfAssessmentRepo extends JpaRepository<edu.campus.navigator.domain.SelfStudy.SelfAssessment, String> {
        List<edu.campus.navigator.domain.SelfStudy.SelfAssessment> findByOwnerId(String ownerId);
        List<edu.campus.navigator.domain.SelfStudy.SelfAssessment> findByCourseId(String courseId);
    }

    public interface SelfAttendanceDayRepo extends JpaRepository<edu.campus.navigator.domain.SelfStudy.SelfAttendanceDay, String> {
        List<edu.campus.navigator.domain.SelfStudy.SelfAttendanceDay> findByOwnerId(String ownerId);
        List<edu.campus.navigator.domain.SelfStudy.SelfAttendanceDay> findByCourseId(String courseId);
        List<edu.campus.navigator.domain.SelfStudy.SelfAttendanceDay> findByOwnerIdAndClassDate(String ownerId, java.time.LocalDate date);
    }

    public interface PersonalRecordRepo extends JpaRepository<edu.campus.navigator.domain.SelfStudy.PersonalRecord, String> {
        List<edu.campus.navigator.domain.SelfStudy.PersonalRecord> findByOwnerIdAndKindOrderByUpdatedAtDesc(String ownerId, String kind);
        List<edu.campus.navigator.domain.SelfStudy.PersonalRecord> findByOwnerIdOrderByUpdatedAtDesc(String ownerId);
        List<edu.campus.navigator.domain.SelfStudy.PersonalRecord> findByOwnerIdAndRefId(String ownerId, String refId);
        List<edu.campus.navigator.domain.SelfStudy.PersonalRecord> findByOwnerIdAndKindAndDayOnBetweenOrderByDayOnDesc(String ownerId, String kind, java.time.LocalDate from, java.time.LocalDate to);
        List<edu.campus.navigator.domain.SelfStudy.PersonalRecord> findByOwnerIdAndKindAndDayOnIsNull(String ownerId, String kind);
        boolean existsByIdAndOwnerId(String id, String ownerId);
        long countByOwnerId(String ownerId);
    }

    public interface SelfClassRepo extends JpaRepository<edu.campus.navigator.domain.SelfStudy.SelfClass, String> {
        List<edu.campus.navigator.domain.SelfStudy.SelfClass> findByOwnerId(String ownerId);
        List<edu.campus.navigator.domain.SelfStudy.SelfClass> findByCourseId(String courseId);
    }

    // ---- Campus map -----------------------------------------------------------
    public interface NodeRepo extends JpaRepository<NodeEntity, String> {
        List<NodeEntity> findByInstitutionId(String institutionId);
        long countByInstitutionId(String institutionId);
    }

    public interface EdgeRepo extends JpaRepository<EdgeEntity, Long> {
        List<EdgeEntity> findByInstitutionId(String institutionId);
        Optional<EdgeEntity> findByInstitutionIdAndFromIdAndToId(String institutionId, String fromId, String toId);
    }

    public interface PoiRepo extends JpaRepository<PoiEntity, String> {
        List<PoiEntity> findByInstitutionId(String institutionId);
    }

    public interface BuildingShapeRepo extends JpaRepository<BuildingShape, String> {
        List<BuildingShape> findByInstitutionId(String institutionId);
    }

    public interface ReportRepo extends JpaRepository<ReportEntity, String> {
        List<ReportEntity> findByInstitutionIdAndResolvedFalseAndExpiresAtAfter(String institutionId, Instant now);
        List<ReportEntity> findByResolvedFalseAndExpiresAtBefore(Instant now);
        Optional<ReportEntity> findFirstByInstitutionIdAndKindAndTargetIdAndResolvedFalseAndExpiresAtAfter(
                String institutionId, ReportKind kind, String targetId, Instant now);
    }

    public interface CheckpointRepo extends JpaRepository<Checkpoint, String> {
        Optional<Checkpoint> findByCodeIgnoreCase(String code);
        List<Checkpoint> findByInstitutionId(String institutionId);
    }

    public interface PresenceRepo extends JpaRepository<PresencePing, String> {
        List<PresencePing> findByInstitutionIdAndCreatedAtAfter(String institutionId, Instant since);
        void deleteByCreatedAtBefore(Instant cutoff);
    }

    public interface TransportRouteRepo extends JpaRepository<TransportRoute, String> {
        List<TransportRoute> findByInstitutionIdOrderByName(String institutionId);
    }

    public interface TransportNoticeRepo extends JpaRepository<TransportNotice, String> {
        List<TransportNotice> findByInstitutionIdAndExpiresAtAfterOrderByCreatedAtDesc(String institutionId, Instant now);
    }

    public interface EmergencyContactRepo extends JpaRepository<EmergencyContact, String> {
        List<EmergencyContact> findByInstitutionIdOrderBySortOrder(String institutionId);
    }

    public interface SafetyAlertRepo extends JpaRepository<SafetyAlert, String> {
        List<SafetyAlert> findByInstitutionIdAndExpiresAtAfterOrderByCreatedAtDesc(String institutionId, Instant now);
    }

    // ---- Academics -------------------------------------------------------------
    public interface CourseRepo extends JpaRepository<Course, String> {
        List<Course> findByInstitutionId(String institutionId);
        List<Course> findByTeacherIdAndTerm(String teacherId, String term);
        List<Course> findByIdIn(Collection<String> ids);
    }

    public interface EnrollmentRepo extends JpaRepository<Enrollment, String> {
        List<Enrollment> findByStudentId(String studentId);
        List<Enrollment> findByCourseId(String courseId);
        List<Enrollment> findByCourseIdIn(Collection<String> courseIds);
        Optional<Enrollment> findByCourseIdAndStudentId(String courseId, String studentId);
        boolean existsByCourseIdAndStudentId(String courseId, String studentId);
    }

    public interface SlotRepo extends JpaRepository<ClassSlot, String> {
        List<ClassSlot> findByCourseIdIn(Collection<String> courseIds);
        List<ClassSlot> findByCourseId(String courseId);
        List<ClassSlot> findByInstitutionId(String institutionId);
    }

    public interface ScheduleChangeRepo extends JpaRepository<ScheduleChange, String> {
        List<ScheduleChange> findByCourseIdInAndDateBetween(Collection<String> courseIds, LocalDate from, LocalDate to);
        List<ScheduleChange> findByInstitutionIdAndDateBetween(String institutionId, LocalDate from, LocalDate to);
    }

    public interface AttendanceRepo extends JpaRepository<AttendanceRecord, String> {
        List<AttendanceRecord> findByStudentId(String studentId);
        List<AttendanceRecord> findByCourseId(String courseId);
        List<AttendanceRecord> findByCourseIdAndDate(String courseId, LocalDate date);
        Optional<AttendanceRecord> findBySlotIdAndDateAndStudentId(String slotId, LocalDate date, String studentId);
        List<AttendanceRecord> findBySlotIdAndDate(String slotId, LocalDate date);
    }

    public interface AssessmentRepo extends JpaRepository<Assessment, String> {
        List<Assessment> findByCourseIdOrderBySortOrder(String courseId);
        List<Assessment> findByCourseIdIn(Collection<String> courseIds);
    }

    public interface MarkRepo extends JpaRepository<MarkEntry, String> {
        List<MarkEntry> findByStudentId(String studentId);
        List<MarkEntry> findByCourseId(String courseId);
        List<MarkEntry> findByAssessmentId(String assessmentId);
        Optional<MarkEntry> findByAssessmentIdAndStudentId(String assessmentId, String studentId);
        void deleteByAssessmentId(String assessmentId);
    }

    public interface CourseWorkRepo extends JpaRepository<CourseWork, String> {
        List<CourseWork> findByCourseIdInOrderByDueAt(Collection<String> courseIds);
    }

    public interface WorkStateRepo extends JpaRepository<WorkState, String> {
        List<WorkState> findByStudentId(String studentId);
        List<WorkState> findByWorkId(String workId);
        Optional<WorkState> findByWorkIdAndStudentId(String workId, String studentId);
    }

    public interface AnnouncementRepo extends JpaRepository<Announcement, String> {
        List<Announcement> findByInstitutionIdAndCourseIdIsNullOrderByCreatedAtDesc(String institutionId);
        List<Announcement> findByCourseIdInOrderByCreatedAtDesc(Collection<String> courseIds);
    }

    // ---- Personal ---------------------------------------------------------------
    public interface TaskRepo extends JpaRepository<PersonalTask, String> {
        List<PersonalTask> findByOwnerIdOrderByDueAt(String ownerId);
    }

    public interface NoteRepo extends JpaRepository<NoteEntry, String> {
        List<NoteEntry> findByOwnerIdOrderByUpdatedAtDesc(String ownerId);
    }

    public interface FileRepo extends JpaRepository<StoredFile, String> {
        List<StoredFile> findByOwnerIdOrderByCreatedAtDesc(String ownerId);
    }

    public interface StudySessionRepo extends JpaRepository<StudySession, String> {
        List<StudySession> findByOwnerIdAndStartedAtAfterOrderByStartedAtDesc(String ownerId, Instant since);
    }

    public interface HabitRepo extends JpaRepository<Habit, String> {
        List<Habit> findByOwnerIdAndArchivedFalse(String ownerId);
    }

    public interface HabitLogRepo extends JpaRepository<HabitLog, String> {
        List<HabitLog> findByOwnerIdAndDayAfter(String ownerId, LocalDate since);
        Optional<HabitLog> findByHabitIdAndDay(String habitId, LocalDate day);
    }

    public interface SavedPlaceRepo extends JpaRepository<SavedPlace, String> {
        List<SavedPlace> findByOwnerIdAndKindOrderByLastUsedAtDesc(String ownerId, String kind);
        Optional<SavedPlace> findByOwnerIdAndKindAndPoiId(String ownerId, String kind, String poiId);
    }

    public interface SavedRouteRepo extends JpaRepository<SavedRoute, String> {
        List<SavedRoute> findByOwnerIdOrderByCreatedAtDesc(String ownerId);
    }

    public interface SearchEntryRepo extends JpaRepository<SearchEntry, String> {
        List<SearchEntry> findByOwnerIdOrderByCreatedAtDesc(String ownerId);
        void deleteByOwnerId(String ownerId);
    }

    public interface InboxRepo extends JpaRepository<InboxNotification, String> {
        List<InboxNotification> findTop100ByUserIdOrderByCreatedAtDesc(String userId);
        List<InboxNotification> findByUserIdAndReadAtIsNull(String userId);
        long countByUserIdAndReadAtIsNull(String userId);
    }

    // ---- Community -------------------------------------------------------------
    public interface PostRepo extends JpaRepository<Post, String> {
        List<Post> findByInstitutionIdAndStatusOrderByCreatedAtDesc(String institutionId, PostStatus status);
    }

    public interface CommentRepo extends JpaRepository<PostComment, String> {
        List<PostComment> findByPostIdOrderByCreatedAt(String postId);
        long countByPostIdAndRemovedFalse(String postId);
    }

    public interface PollVoteRepo extends JpaRepository<PollVote, String> {
        List<PollVote> findByPostId(String postId);
        Optional<PollVote> findByPostIdAndVoterId(String postId, String voterId);
    }

    public interface LostFoundRepo extends JpaRepository<LostFoundItem, String> {
        List<LostFoundItem> findByInstitutionIdOrderByCreatedAtDesc(String institutionId);
    }

    public interface ClaimRepo extends JpaRepository<LostFoundClaim, String> {
        List<LostFoundClaim> findByItemId(String itemId);
        Optional<LostFoundClaim> findByItemIdAndClaimantId(String itemId, String claimantId);
    }

    public interface EventRepo extends JpaRepository<CampusEvent, String> {
        List<CampusEvent> findByInstitutionIdAndEndsAtAfterOrderByStartsAt(String institutionId, Instant now);
    }

    public interface RsvpRepo extends JpaRepository<EventRsvp, String> {
        List<EventRsvp> findByUserId(String userId);
        long countByEventId(String eventId);
        List<EventRsvp> findByEventId(String eventId);
        Optional<EventRsvp> findByEventIdAndUserId(String eventId, String userId);
    }

    public interface ClubRepo extends JpaRepository<Club, String> {
        List<Club> findByInstitutionIdOrderByName(String institutionId);
    }

    public interface ClubMemberRepo extends JpaRepository<ClubMember, String> {
        List<ClubMember> findByUserId(String userId);
        long countByClubId(String clubId);
        List<ClubMember> findByClubId(String clubId);
        Optional<ClubMember> findByClubIdAndUserId(String clubId, String userId);
    }

    public interface GroupRepo extends JpaRepository<ChatGroup, String> {
        List<ChatGroup> findByIdIn(Collection<String> ids);
        List<ChatGroup> findByCourseId(String courseId);
        Optional<ChatGroup> findFirstByCourseIdAndKind(String courseId, GroupKind kind);
        Optional<ChatGroup> findFirstByInstitutionIdAndKindAndDepartment(String institutionId, GroupKind kind, String department);
    }

    public interface GroupMemberRepo extends JpaRepository<GroupMember, String> {
        List<GroupMember> findByUserId(String userId);
        List<GroupMember> findByGroupId(String groupId);
        Optional<GroupMember> findByGroupIdAndUserId(String groupId, String userId);
        boolean existsByGroupIdAndUserId(String groupId, String userId);
    }

    public interface GroupMessageRepo extends JpaRepository<GroupMessage, String> {
        List<GroupMessage> findTop200ByGroupIdOrderByCreatedAtDesc(String groupId);
        Optional<GroupMessage> findFirstByGroupIdOrderByCreatedAtDesc(String groupId);
        List<GroupMessage> findByGroupId(String groupId);
    }

    public interface UserBlockRepo extends JpaRepository<edu.campus.navigator.domain.Community.UserBlock, String> {
        List<edu.campus.navigator.domain.Community.UserBlock> findByBlockerIdOrderByCreatedAtDesc(String blockerId);
        List<edu.campus.navigator.domain.Community.UserBlock> findByBlockerIdOrBlockedId(String blockerId, String blockedId);
        Optional<edu.campus.navigator.domain.Community.UserBlock> findByBlockerIdAndBlockedId(String blockerId, String blockedId);
    }

    public interface UserReportRepo extends JpaRepository<edu.campus.navigator.domain.Community.UserReport, String> {
        List<edu.campus.navigator.domain.Community.UserReport> findByInstitutionIdAndStatusOrderByCreatedAtDesc(String institutionId, String status);
        long countByReporterIdAndCreatedAtAfter(String reporterId, java.time.Instant after);
    }

    public interface ThreadRepo extends JpaRepository<MessageThread, String> {
        List<MessageThread> findByUserAOrUserBOrderByLastMessageAtDesc(String a, String b);
        Optional<MessageThread> findFirstByUserAAndUserBAndContextLink(String a, String b, String contextLink);
    }

    public interface ThreadMessageRepo extends JpaRepository<ThreadMessage, String> {
        List<ThreadMessage> findByThreadIdOrderByCreatedAt(String threadId);
        Optional<ThreadMessage> findFirstByThreadIdOrderByCreatedAtDesc(String threadId);
    }
}
