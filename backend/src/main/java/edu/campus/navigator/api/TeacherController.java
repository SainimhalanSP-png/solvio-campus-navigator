package edu.campus.navigator.api;

import edu.campus.navigator.domain.Academic.*;
import edu.campus.navigator.domain.Enums.*;
import edu.campus.navigator.domain.Institution;
import edu.campus.navigator.domain.PoiEntity;
import edu.campus.navigator.domain.UserAccount;
import edu.campus.navigator.repo.Repositories.*;
import edu.campus.navigator.security.AuthUser;
import edu.campus.navigator.service.AcademicService;
import edu.campus.navigator.service.GradeScale;
import edu.campus.navigator.service.InboxService;
import edu.campus.navigator.util.Http;
import edu.campus.navigator.util.Obj;
import java.time.*;
import java.time.format.DateTimeFormatter;
import java.util.*;
import java.util.function.Function;
import java.util.stream.Collectors;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

/**
 * The teacher area. Only reachable with a teacher token, and every endpoint checks that the course
 * belongs to the caller — a teacher manages their own classes only.
 */
@RestController
@RequestMapping("/api/v1/teacher")
public class TeacherController {
    private static final DateTimeFormatter DAY = DateTimeFormatter.ofPattern("EEE d MMM");

    private final AcademicService academics; private final InboxService inbox;
    private final CourseRepo courses; private final EnrollmentRepo enrollments; private final SlotRepo slots;
    private final ScheduleChangeRepo changes; private final AttendanceRepo attendance; private final AssessmentRepo assessments;
    private final MarkRepo marks; private final CourseWorkRepo work; private final WorkStateRepo workStates;
    private final AnnouncementRepo announcements; private final UserRepo users; private final PoiRepo pois;

    public TeacherController(AcademicService academics, InboxService inbox, CourseRepo courses, EnrollmentRepo enrollments,
                             SlotRepo slots, ScheduleChangeRepo changes, AttendanceRepo attendance, AssessmentRepo assessments,
                             MarkRepo marks, CourseWorkRepo work, WorkStateRepo workStates, AnnouncementRepo announcements,
                             UserRepo users, PoiRepo pois) {
        this.academics = academics; this.inbox = inbox; this.courses = courses; this.enrollments = enrollments; this.slots = slots;
        this.changes = changes; this.attendance = attendance; this.assessments = assessments; this.marks = marks; this.work = work;
        this.workStates = workStates; this.announcements = announcements; this.users = users; this.pois = pois;
    }

    // ---- Dashboard & overview -------------------------------------------------------

    @GetMapping("/dashboard")
    public Obj dashboard(AuthUser user) {
        Institution inst = academics.institution(user.institutionId());
        List<Course> mine = academics.currentCoursesOfTeacher(inst, user.id());
        LocalDate today = academics.today(inst);
        LocalTime now = LocalTime.now(academics.zone(inst));
        List<Obj> todays = academics.occurrences(inst, mine, today, today);
        // Classes that have started today but have no attendance yet.
        List<Obj> pending = new ArrayList<>();
        for (Obj o : todays) {
            if ("cancelled".equals(o.get("status")) || o.get("slotId") == null) continue;
            if (LocalTime.parse((String) o.get("start")).isAfter(now)) continue;
            if (attendance.findBySlotIdAndDate((String) o.get("slotId"), today).isEmpty()) pending.add(o);
        }
        Obj next = academics.occurrences(inst, mine, today, today.plusDays(7)).stream()
                .filter(o -> !"cancelled".equals(o.get("status")))
                .filter(o -> !today.toString().equals(o.get("date")) || LocalTime.parse((String) o.get("end")).isAfter(now))
                .findFirst().orElse(null);
        List<Obj> courseCards = mine.stream().map(c -> courseSummary(inst, c)).toList();
        Instant soon = Instant.now().plus(Duration.ofDays(14));
        Map<String, Course> byId = mine.stream().collect(Collectors.toMap(c -> c.id, Function.identity()));
        List<Obj> upcoming = work.findByCourseIdInOrderByDueAt(byId.keySet()).stream()
                .filter(w -> w.dueAt != null && w.dueAt.isAfter(Instant.now()) && w.dueAt.isBefore(soon))
                .map(w -> workDto(w, byId.get(w.courseId))).toList();
        return Obj.of().with("today", todays).with("todayDate", today.toString()).with("nextClass", next)
                .with("pendingAttendance", pending).with("courses", courseCards).with("upcomingWork", upcoming)
                .with("atRiskTotal", courseCards.stream().mapToInt(c -> (Integer) c.get("atRisk")).sum());
    }

    @GetMapping("/courses")
    public List<Obj> myCourses(AuthUser user) {
        Institution inst = academics.institution(user.institutionId());
        return academics.currentCoursesOfTeacher(inst, user.id()).stream().map(c -> courseSummary(inst, c)).toList();
    }

    @GetMapping("/timetable")
    public List<Obj> timetable(AuthUser user, @RequestParam(required = false) String from, @RequestParam(required = false) String to) {
        Institution inst = academics.institution(user.institutionId());
        return academics.occurrences(inst, academics.currentCoursesOfTeacher(inst, user.id()), range(inst, from, to)[0], range(inst, from, to)[1]);
    }

    /** Course detail with the class roster — visible to the course's teacher only. */
    @GetMapping("/courses/{id}")
    public Obj course(AuthUser user, @PathVariable String id) {
        Course c = own(user, id);
        Institution inst = academics.institution(user.institutionId());
        GradeScale scale = academics.scale(inst);
        Map<String, PoiEntity> poiMap = academics.poisById(inst.id);
        List<Assessment> courseAssessments = assessments.findByCourseIdOrderBySortOrder(c.id);
        List<Obj> roster = roster(inst, c, courseAssessments, scale);
        List<Obj> weekly = slots.findByCourseId(c.id).stream()
                .sorted(Comparator.comparingInt((ClassSlot s) -> s.weekday).thenComparing(s -> s.start))
                .map(s -> Obj.of().with("id", s.id).with("weekday", s.weekday).with("start", s.start).with("end", s.end)
                        .with("kind", s.kind).with("poiId", s.poiId).with("room", AcademicService.roomLabel(poiMap.get(s.poiId)))).toList();
        List<Obj> assessmentList = courseAssessments.stream().map(a -> {
            List<MarkEntry> ms = marks.findByAssessmentId(a.id);
            OptionalDouble avg = ms.stream().mapToDouble(m -> m.score).average();
            return Obj.of().with("id", a.id).with("name", a.name).with("maxMarks", a.maxMarks).with("weight", a.weight)
                    .with("kind", a.kind.name()).with("date", a.date == null ? null : a.date.toString()).with("published", a.published)
                    .with("graded", ms.size()).with("average", avg.isPresent() ? AcademicService.round1(avg.getAsDouble()) : null);
        }).toList();
        List<Obj> workList = work.findByCourseIdInOrderByDueAt(List.of(c.id)).stream().map(w -> {
            long done = workStates.findByWorkId(w.id).stream().filter(s -> s.done).count();
            return workDto(w, c).with("doneCount", done);
        }).toList();
        LocalDate today = academics.today(inst);
        List<Obj> changeList = changes.findByCourseIdInAndDateBetween(List.of(c.id), today.minusDays(1), today.plusDays(60)).stream()
                .map(ch -> Obj.of().with("id", ch.id).with("slotId", ch.slotId).with("date", ch.date.toString()).with("type", ch.type.name())
                        .with("newRoom", ch.newPoiId == null ? null : AcademicService.roomLabel(poiMap.get(ch.newPoiId)))
                        .with("newStart", ch.newStart).with("newEnd", ch.newEnd).with("note", ch.note)).toList();
        return Obj.of().with("id", c.id).with("code", c.code).with("name", c.name).with("credits", c.credits).with("lab", c.lab)
                .with("description", c.description).with("slots", weekly).with("roster", roster)
                .with("assessments", assessmentList).with("coursework", workList).with("scheduleChanges", changeList)
                .with("announcements", announcements.findByCourseIdInOrderByCreatedAtDesc(List.of(c.id)).stream()
                        .map(a -> StudentController.announcementDto(a, c, null)).toList())
                .with("attendanceTaken", attendance.findByCourseId(c.id).stream()
                        .filter(r -> !r.date.isBefore(today.minusDays(21)))
                        .map(r -> r.slotId + "|" + r.date).distinct().toList())
                .with("summary", courseSummary(inst, c))
                .with("attendanceTarget", inst.attendanceTarget);
    }

    // ---- Attendance -------------------------------------------------------------------

    @GetMapping("/courses/{id}/attendance")
    public Obj attendanceSheet(AuthUser user, @PathVariable String id, @RequestParam String slotId, @RequestParam String date) {
        Course c = own(user, id);
        ClassSlot slot = slots.findById(slotId).filter(s -> s.courseId.equals(c.id)).orElseThrow(() -> Http.notFound("Class"));
        LocalDate d = LocalDate.parse(date);
        Map<String, AttendanceRecord> existing = attendance.findBySlotIdAndDate(slot.id, d).stream()
                .collect(Collectors.toMap(r -> r.studentId, Function.identity(), (a, b) -> a));
        Map<String, UserAccount> students = students(c);
        List<Obj> rows = students.values().stream().sorted(Comparator.comparing(u -> u.name)).map(u -> {
            AttendanceRecord r = existing.get(u.id);
            return Obj.of().with("studentId", u.id).with("name", u.name).with("memberNumber", u.memberNumber)
                    .with("present", r == null ? null : r.present);
        }).toList();
        return Obj.of().with("courseId", c.id).with("code", c.code).with("slotId", slot.id).with("date", d.toString())
                .with("start", slot.start).with("end", slot.end).with("alreadyTaken", !existing.isEmpty()).with("students", rows);
    }

    public record AttendanceEntry(String studentId, boolean present) {}
    public record AttendanceSubmit(String slotId, String date, List<AttendanceEntry> records) {}

    @PostMapping("/courses/{id}/attendance")
    @Transactional
    public Obj submitAttendance(AuthUser user, @PathVariable String id, @RequestBody AttendanceSubmit body) {
        Course c = own(user, id);
        Institution inst = academics.institution(user.institutionId());
        ClassSlot slot = slots.findById(Http.required(body.slotId(), "slotId")).filter(s -> s.courseId.equals(c.id))
                .orElseThrow(() -> Http.notFound("Class"));
        LocalDate d = LocalDate.parse(Http.required(body.date(), "date"));
        if (d.isAfter(academics.today(inst))) throw Http.bad("You can't take attendance for a future class");
        Set<String> enrolled = enrollments.findByCourseId(c.id).stream().map(e -> e.studentId).collect(Collectors.toSet());
        int saved = 0;
        for (AttendanceEntry e : body.records() == null ? List.<AttendanceEntry>of() : body.records()) {
            if (!enrolled.contains(e.studentId())) continue;
            AttendanceRecord r = attendance.findBySlotIdAndDateAndStudentId(slot.id, d, e.studentId()).orElseGet(() -> {
                AttendanceRecord n = new AttendanceRecord();
                n.institutionId = inst.id;
                n.courseId = c.id;
                n.slotId = slot.id;
                n.date = d;
                n.studentId = e.studentId();
                return n;
            });
            r.present = e.present();
            r.markedBy = user.id();
            attendance.save(r);
            saved++;
        }
        attendance.flush();
        // Warn students who just dropped under the institution's target (private, to each of them only).
        List<String> warn = new ArrayList<>();
        for (String sid : enrolled) {
            List<AttendanceRecord> recs = attendance.findByStudentId(sid).stream().filter(r -> r.courseId.equals(c.id)).toList();
            Obj s = academics.attendanceSummary(c, recs, inst.attendanceTarget);
            if ("critical".equals(s.get("status")) && recs.stream().anyMatch(r -> r.date.equals(d) && !r.present)) warn.add(sid);
        }
        if (!warn.isEmpty()) {
            inbox.notify(inst.id, warn, NotificationKind.attendance, "Attendance below " + (int) inst.attendanceTarget + "% in " + c.code,
                    "You were marked absent on " + d.format(DAY) + ". Open Attendance to see how many classes you need to recover.",
                    "attendance:" + c.id);
        }
        return Obj.of().with("saved", saved);
    }

    // ---- Assessments & marks ------------------------------------------------------------

    public record AssessmentBody(String name, Double maxMarks, Double weight, AssessmentKind kind, String date, Boolean published) {}

    @PostMapping("/courses/{id}/assessments")
    @Transactional
    public Assessment createAssessment(AuthUser user, @PathVariable String id, @RequestBody AssessmentBody b) {
        Course c = own(user, id);
        Assessment a = new Assessment();
        a.institutionId = c.institutionId;
        a.courseId = c.id;
        a.sortOrder = assessments.findByCourseIdOrderBySortOrder(c.id).size();
        apply(a, b, c);
        return assessments.save(a);
    }

    @PutMapping("/assessments/{id}")
    @Transactional
    public Assessment updateAssessment(AuthUser user, @PathVariable String id, @RequestBody AssessmentBody b) {
        Assessment a = assessments.findById(id).orElseThrow(() -> Http.notFound("Assessment"));
        Course c = own(user, a.courseId);
        boolean wasPublished = a.published;
        apply(a, b, c);
        assessments.save(a);
        if (!wasPublished && a.published) {
            // Marks entered while it was hidden become visible now: tell exactly the students who have one.
            List<String> graded = marks.findByAssessmentId(a.id).stream().map(m -> m.studentId).distinct().toList();
            if (!graded.isEmpty()) {
                inbox.notify(c.institutionId, graded, NotificationKind.grade, "New marks in " + c.code,
                        a.name + " has been graded. Open Academics to see how it changes your grade.", "course:" + c.id);
            }
        }
        return a;
    }

    @DeleteMapping("/assessments/{id}")
    @Transactional
    public void deleteAssessment(AuthUser user, @PathVariable String id) {
        Assessment a = assessments.findById(id).orElseThrow(() -> Http.notFound("Assessment"));
        own(user, a.courseId);
        marks.deleteByAssessmentId(a.id);
        assessments.delete(a);
    }

    private void apply(Assessment a, AssessmentBody b, Course c) {
        if (b.name() != null) a.name = Http.required(Http.clip(b.name(), 80), "name");
        if (a.name == null) throw Http.bad("name is required");
        if (b.maxMarks() != null) a.maxMarks = b.maxMarks();
        if (b.weight() != null) a.weight = b.weight();
        if (a.maxMarks <= 0) throw Http.bad("Maximum marks must be more than 0");
        if (a.weight < 0 || a.weight > 100) throw Http.bad("Weight must be between 0 and 100");
        double others = assessments.findByCourseIdOrderBySortOrder(c.id).stream()
                .filter(x -> !x.id.equals(a.id)).mapToDouble(x -> x.weight).sum();
        if (others + a.weight > 100.001) throw Http.bad("Weights would add up to " + (others + a.weight) + "%. Keep the total at 100% or less.");
        if (b.kind() != null) a.kind = b.kind();
        if (b.date() != null) a.date = b.date().isBlank() ? null : LocalDate.parse(b.date());
        if (b.published() != null) a.published = b.published();
    }

    @GetMapping("/assessments/{id}/marks")
    public Obj marksSheet(AuthUser user, @PathVariable String id) {
        Assessment a = assessments.findById(id).orElseThrow(() -> Http.notFound("Assessment"));
        Course c = own(user, a.courseId);
        Map<String, MarkEntry> byStudent = marks.findByAssessmentId(a.id).stream()
                .collect(Collectors.toMap(m -> m.studentId, Function.identity(), (x, y) -> x));
        List<Obj> rows = students(c).values().stream().sorted(Comparator.comparing(u -> u.name)).map(u -> {
            MarkEntry m = byStudent.get(u.id);
            return Obj.of().with("studentId", u.id).with("name", u.name).with("memberNumber", u.memberNumber)
                    .with("score", m == null ? null : m.score);
        }).toList();
        return Obj.of().with("assessmentId", a.id).with("name", a.name).with("maxMarks", a.maxMarks).with("weight", a.weight)
                .with("courseCode", c.code).with("students", rows);
    }

    public record MarkBody(String studentId, Double score) {}

    @PutMapping("/assessments/{id}/marks")
    @Transactional
    public Obj saveMarks(AuthUser user, @PathVariable String id, @RequestBody List<MarkBody> body) {
        Assessment a = assessments.findById(id).orElseThrow(() -> Http.notFound("Assessment"));
        Course c = own(user, a.courseId);
        Set<String> enrolled = enrollments.findByCourseId(c.id).stream().map(e -> e.studentId).collect(Collectors.toSet());
        List<String> changed = new ArrayList<>();
        for (MarkBody m : body) {
            if (!enrolled.contains(m.studentId())) continue;
            Optional<MarkEntry> existing = marks.findByAssessmentIdAndStudentId(a.id, m.studentId());
            if (m.score() == null) {
                existing.ifPresent(marks::delete);
                continue;
            }
            if (m.score() < 0 || m.score() > a.maxMarks) throw Http.bad("Scores must be between 0 and " + a.maxMarks);
            MarkEntry e = existing.orElseGet(() -> {
                MarkEntry n = new MarkEntry();
                n.institutionId = c.institutionId;
                n.assessmentId = a.id;
                n.courseId = c.id;
                n.studentId = m.studentId();
                return n;
            });
            if (existing.isEmpty() || e.score != m.score()) changed.add(m.studentId());
            e.score = m.score();
            e.enteredBy = user.id();
            e.updatedAt = Instant.now();
            marks.save(e);
        }
        if (!changed.isEmpty() && a.published) {
            inbox.notify(c.institutionId, changed, NotificationKind.grade, "New marks in " + c.code,
                    a.name + " has been graded. Open Academics to see how it changes your grade.", "course:" + c.id);
        }
        return Obj.of().with("updated", changed.size());
    }

    // ---- Coursework ------------------------------------------------------------------

    public record WorkBody(WorkType type, String title, String details, String dueAt, String poiId) {}

    @PostMapping("/courses/{id}/coursework")
    @Transactional
    public Obj createWork(AuthUser user, @PathVariable String id, @RequestBody WorkBody b) {
        Course c = own(user, id);
        CourseWork w = new CourseWork();
        w.institutionId = c.institutionId;
        w.courseId = c.id;
        w.type = b.type() == null ? WorkType.assignment : b.type();
        w.title = Http.required(Http.clip(b.title(), 120), "title");
        w.details = Http.clip(b.details(), 1500);
        w.dueAt = b.dueAt() == null || b.dueAt().isBlank() ? null : Instant.parse(b.dueAt());
        if (w.dueAt != null && w.dueAt.isBefore(Instant.now())) throw Http.bad("The due date has already passed. Pick a time in the future.");
        w.poiId = validPoi(user, b.poiId());
        w.createdBy = user.id();
        work.save(w);
        Institution inst = academics.institution(c.institutionId);
        String due = w.dueAt == null ? "" : " — due " + w.dueAt.atZone(academics.zone(inst)).format(DateTimeFormatter.ofPattern("EEE d MMM, h:mm a"));
        inbox.notify(c.institutionId, studentIds(c), NotificationKind.coursework,
                capital(w.type.name()) + " in " + c.code + ": " + w.title, (w.details == null ? "" : w.details) + due, "planner:" + w.id);
        return workDto(w, c);
    }

    @DeleteMapping("/coursework/{id}")
    @Transactional
    public void deleteWork(AuthUser user, @PathVariable String id) {
        CourseWork w = work.findById(id).orElseThrow(() -> Http.notFound("Coursework"));
        own(user, w.courseId);
        workStates.deleteAll(workStates.findByWorkId(w.id));
        work.delete(w);
    }

    // ---- Announcements ------------------------------------------------------------------

    public record AnnouncementBody(String title, String body, Boolean pinned) {}

    @PostMapping("/courses/{id}/announcements")
    @Transactional
    public Obj announce(AuthUser user, @PathVariable String id, @RequestBody AnnouncementBody b) {
        Course c = own(user, id);
        Announcement a = new Announcement();
        a.institutionId = c.institutionId;
        a.courseId = c.id;
        a.authorId = user.id();
        a.title = Http.required(Http.clip(b.title(), 120), "title");
        a.body = Http.clip(b.body(), 2000);
        a.pinned = Boolean.TRUE.equals(b.pinned());
        announcements.save(a);
        inbox.notify(c.institutionId, studentIds(c), NotificationKind.announcement, c.code + ": " + a.title,
                a.body == null ? "" : a.body, "course:" + c.id);
        return StudentController.announcementDto(a, c, user.account());
    }

    @DeleteMapping("/announcements/{id}")
    @Transactional
    public void deleteAnnouncement(AuthUser user, @PathVariable String id) {
        Announcement a = announcements.findById(id).orElseThrow(() -> Http.notFound("Announcement"));
        if (a.courseId == null) throw Http.notFound("Announcement");
        own(user, a.courseId);
        announcements.delete(a);
    }

    // ---- Schedule changes: cancel / room change / reschedule / extra class --------------------

    public record ChangeBody(String slotId, String date, ChangeType type, String newPoiId, String newStart, String newEnd, String note) {}

    @PostMapping("/courses/{id}/schedule-changes")
    @Transactional
    public Obj changeSchedule(AuthUser user, @PathVariable String id, @RequestBody ChangeBody b) {
        Course c = own(user, id);
        Institution inst = academics.institution(c.institutionId);
        if (b.type() == null) throw Http.bad("type is required");
        LocalDate d = LocalDate.parse(Http.required(b.date(), "date"));
        if (d.isBefore(academics.today(inst))) throw Http.bad("That day has already passed.");
        ClassSlot slot = null;
        if (b.type() != ChangeType.extra) {
            slot = slots.findById(Http.required(b.slotId(), "slotId")).filter(s -> s.courseId.equals(c.id))
                    .orElseThrow(() -> Http.notFound("Class"));
            if (slot.weekday != d.getDayOfWeek().getValue()) throw Http.bad("That class doesn't meet on " + d.getDayOfWeek());
            String slotId = slot.id;
            boolean taken = changes.findByCourseIdInAndDateBetween(List.of(c.id), d, d).stream().anyMatch(x -> slotId.equals(x.slotId));
            if (taken) throw Http.conflict("This class already has a change on " + d.format(DAY) + ". Undo it first to make a different one.");
        }
        String poiId = validPoi(user, b.newPoiId());
        if ((b.type() == ChangeType.roomChange || b.type() == ChangeType.extra) && poiId == null) throw Http.bad("Choose a room");
        if (b.type() == ChangeType.extra || b.type() == ChangeType.rescheduled) {
            LocalTime s = LocalTime.parse(Http.required(b.newStart(), "newStart"));
            LocalTime e = LocalTime.parse(Http.required(b.newEnd(), "newEnd"));
            if (!e.isAfter(s)) throw Http.bad("End time must be after start time");
        }
        ScheduleChange ch = new ScheduleChange();
        ch.institutionId = c.institutionId;
        ch.courseId = c.id;
        ch.slotId = slot == null ? null : slot.id;
        ch.date = d;
        ch.type = b.type();
        ch.newPoiId = poiId;
        ch.newStart = b.newStart();
        ch.newEnd = b.newEnd();
        ch.note = Http.clip(b.note(), 300);
        ch.createdBy = user.id();
        changes.save(ch);

        PoiEntity room = poiId == null ? null : pois.findById(poiId).orElse(null);
        String when = d.format(DAY) + (slot != null ? " (" + slot.start + ")" : "");
        String note = ch.note == null ? "" : " " + ch.note;
        switch (b.type()) {
            case cancelled -> inbox.notify(inst.id, studentIds(c), NotificationKind.cancellation,
                    c.code + " cancelled on " + when, c.name + " won't meet." + note, "timetable:" + d);
            case roomChange -> inbox.notify(inst.id, studentIds(c), NotificationKind.roomChange,
                    c.code + " moved to " + AcademicService.roomLabel(room), "On " + when + "." + note, "nav:" + poiId);
            case rescheduled -> inbox.notify(inst.id, studentIds(c), NotificationKind.roomChange,
                    c.code + " rescheduled on " + d.format(DAY), "New time " + b.newStart() + "–" + b.newEnd()
                            + (room != null ? " in " + AcademicService.roomLabel(room) : "") + "." + note, "timetable:" + d);
            case extra -> inbox.notify(inst.id, studentIds(c), NotificationKind.announcement,
                    "Extra " + c.code + " class on " + d.format(DAY), b.newStart() + "–" + b.newEnd() + " in "
                            + AcademicService.roomLabel(room) + "." + note, "timetable:" + d);
        }
        return Obj.of().with("id", ch.id).with("type", ch.type.name()).with("date", ch.date.toString());
    }

    @DeleteMapping("/schedule-changes/{id}")
    @Transactional
    public void undoChange(AuthUser user, @PathVariable String id) {
        ScheduleChange ch = changes.findById(id).orElseThrow(() -> Http.notFound("Change"));
        Course c = own(user, ch.courseId);
        changes.delete(ch);
        inbox.notify(c.institutionId, studentIds(c), NotificationKind.announcement, c.code + " schedule restored",
                "The change for " + ch.date.format(DAY) + " was withdrawn — the class is back to its usual time and room.", "timetable:" + ch.date);
    }

    // ---- helpers ---------------------------------------------------------------------

    private Course own(AuthUser user, String courseId) {
        Course c = courses.findById(courseId).orElseThrow(() -> Http.notFound("Course"));
        if (!user.id().equals(c.teacherId)) throw Http.notFound("Course");
        return c;
    }

    private String validPoi(AuthUser user, String poiId) {
        if (poiId == null || poiId.isBlank()) return null;
        return pois.findById(poiId).filter(p -> p.institutionId.equals(user.institutionId()))
                .map(p -> p.id).orElseThrow(() -> Http.bad("Unknown room"));
    }

    private List<String> studentIds(Course c) {
        return enrollments.findByCourseId(c.id).stream().map(e -> e.studentId).toList();
    }

    private Map<String, UserAccount> students(Course c) {
        return academics.usersById(studentIds(c));
    }

    private List<Obj> roster(Institution inst, Course c, List<Assessment> courseAssessments, GradeScale scale) {
        Map<String, List<AttendanceRecord>> att = attendance.findByCourseId(c.id).stream().collect(Collectors.groupingBy(r -> r.studentId));
        Map<String, Map<String, MarkEntry>> markMap = new HashMap<>();
        for (MarkEntry m : marks.findByCourseId(c.id)) markMap.computeIfAbsent(m.studentId, k -> new HashMap<>()).put(m.assessmentId, m);
        return students(c).values().stream().sorted(Comparator.comparing(u -> u.name)).map(u -> {
            Obj a = academics.attendanceSummary(c, att.getOrDefault(u.id, List.of()), inst.attendanceTarget);
            Obj p = academics.courseProgress(c, courseAssessments, markMap.getOrDefault(u.id, Map.of()), scale);
            Double current = (Double) p.get("currentPercent");
            boolean atRisk = "critical".equals(a.get("status")) || (current != null && current < 50);
            return Obj.of().with("studentId", u.id).with("name", u.name).with("memberNumber", u.memberNumber)
                    .with("attendancePercent", a.get("percent")).with("attendanceStatus", a.get("status"))
                    .with("currentPercent", current).with("projectedGrade", p.get("projectedGrade")).with("atRisk", atRisk);
        }).toList();
    }

    private Obj courseSummary(Institution inst, Course c) {
        List<Obj> roster = roster(inst, c, assessments.findByCourseIdOrderBySortOrder(c.id), academics.scale(inst));
        OptionalDouble att = roster.stream().mapToDouble(r -> ((Number) r.get("attendancePercent")).doubleValue()).average();
        OptionalDouble perf = roster.stream().filter(r -> r.get("currentPercent") != null)
                .mapToDouble(r -> ((Number) r.get("currentPercent")).doubleValue()).average();
        return Obj.of().with("id", c.id).with("code", c.code).with("name", c.name).with("credits", c.credits).with("lab", c.lab)
                .with("students", roster.size())
                .with("averageAttendance", att.isPresent() ? AcademicService.round1(att.getAsDouble()) : null)
                .with("averagePerformance", perf.isPresent() ? AcademicService.round1(perf.getAsDouble()) : null)
                .with("atRisk", (int) roster.stream().filter(r -> (Boolean) r.get("atRisk")).count());
    }

    private static Obj workDto(CourseWork w, Course c) {
        return Obj.of().with("id", w.id).with("courseId", c.id).with("code", c.code).with("type", w.type.name())
                .with("title", w.title).with("details", w.details).with("dueAt", w.dueAt == null ? null : w.dueAt.toString())
                .with("poiId", w.poiId);
    }

    private static String capital(String s) { return s.isEmpty() ? s : Character.toUpperCase(s.charAt(0)) + s.substring(1); }

    /** Defaults to the current Monday–Sunday week when no range is given. */
    private LocalDate[] range(Institution inst, String from, String to) {
        LocalDate start = from == null ? edu.campus.navigator.service.AcademicService.mondayOf(academics.today(inst)) : LocalDate.parse(from);
        return new LocalDate[]{start, to == null ? start.plusDays(6) : LocalDate.parse(to)};
    }
}
