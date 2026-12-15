package edu.campus.navigator.api;

import edu.campus.navigator.domain.Academic.*;
import edu.campus.navigator.domain.Institution;
import edu.campus.navigator.domain.Personal.PersonalTask;
import edu.campus.navigator.domain.PoiEntity;
import edu.campus.navigator.domain.UserAccount;
import edu.campus.navigator.repo.Repositories.*;
import edu.campus.navigator.security.AuthUser;
import edu.campus.navigator.service.AcademicService;
import edu.campus.navigator.util.Http;
import edu.campus.navigator.util.Obj;
import java.time.*;
import java.util.*;
import java.util.function.Function;
import java.util.stream.Collectors;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

/**
 * The student area. Only reachable with a student token (AuthInterceptor), and every query is scoped to
 * the caller's own id and enrolments — a student never sees another student's marks or attendance,
 * nor any teacher-only data such as class rosters.
 */
@RestController
@RequestMapping("/api/v1/student")
public class StudentController {
    private final AcademicService academics;
    private final EnrollmentRepo enrollments; private final CourseRepo courses; private final SlotRepo slots;
    private final AttendanceRepo attendance; private final AssessmentRepo assessments; private final MarkRepo marks;
    private final CourseWorkRepo work; private final WorkStateRepo workStates; private final AnnouncementRepo announcements;
    private final TaskRepo tasks; private final InboxRepo inbox; private final UserRepo users;

    public StudentController(AcademicService academics, EnrollmentRepo enrollments, CourseRepo courses, SlotRepo slots,
                             AttendanceRepo attendance, AssessmentRepo assessments, MarkRepo marks, CourseWorkRepo work,
                             WorkStateRepo workStates, AnnouncementRepo announcements, TaskRepo tasks, InboxRepo inbox, UserRepo users) {
        this.academics = academics; this.enrollments = enrollments; this.courses = courses; this.slots = slots;
        this.attendance = attendance; this.assessments = assessments; this.marks = marks; this.work = work;
        this.workStates = workStates; this.announcements = announcements; this.tasks = tasks; this.inbox = inbox; this.users = users;
    }

    @GetMapping("/dashboard")
    public Obj dashboard(AuthUser user) {
        Institution inst = academics.institution(user.institutionId());
        List<Course> mine = academics.currentCoursesOfStudent(inst, user.id());
        LocalDate today = academics.today(inst);
        LocalTime now = LocalTime.now(academics.zone(inst));
        List<Obj> week = academics.occurrences(inst, mine, today, today.plusDays(7));
        List<Obj> todays = week.stream().filter(o -> today.toString().equals(o.get("date"))).toList();
        Obj next = week.stream()
                .filter(o -> !"cancelled".equals(o.get("status")))
                .filter(o -> !today.toString().equals(o.get("date")) || LocalTime.parse((String) o.get("end")).isAfter(now))
                .findFirst().orElse(null);

        Map<String, List<AttendanceRecord>> att = attendance.findByStudentId(user.id()).stream()
                .collect(Collectors.groupingBy(r -> r.courseId));
        List<Obj> summaries = mine.stream()
                .map(c -> academics.attendanceSummary(c, att.getOrDefault(c.id, List.of()), inst.attendanceTarget)).toList();
        int attended = summaries.stream().mapToInt(s -> (Integer) s.get("attended")).sum();
        int total = summaries.stream().mapToInt(s -> (Integer) s.get("total")).sum();
        List<Obj> atRisk = summaries.stream().filter(s -> !"safe".equals(s.get("status")))
                .map(s -> { Obj c = Obj.of(); c.putAll(s); c.remove("history"); return c; }).toList();

        return Obj.of()
                .with("today", todays)
                .with("todayDate", today.toString())
                .with("freePeriods", academics.freePeriods(todays))
                .with("nextClass", next)
                .with("attendance", Obj.of().with("attended", attended).with("total", total)
                        .with("percent", total == 0 ? 100.0 : AcademicService.round1(attended * 100.0 / total))
                        .with("target", inst.attendanceTarget).with("atRisk", atRisk))
                .with("deadlines", deadlines(user, mine, 6))
                .with("announcements", announcementList(user, mine).stream().limit(4).toList())
                .with("unreadNotifications", inbox.findByUserIdAndReadAtIsNull(user.id()).size());
    }

    @GetMapping("/timetable")
    public List<Obj> timetable(AuthUser user, @RequestParam(required = false) String from, @RequestParam(required = false) String to) {
        Institution inst = academics.institution(user.institutionId());
        return academics.occurrences(inst, academics.currentCoursesOfStudent(inst, user.id()), range(inst, from, to)[0], range(inst, from, to)[1]);
    }

    @GetMapping("/academics")
    public Obj academicsOverview(AuthUser user) {
        Institution inst = academics.institution(user.institutionId());
        return academics.studentAcademics(inst, user.account());
    }

    @GetMapping("/attendance")
    public Obj attendanceOverview(AuthUser user) {
        Institution inst = academics.institution(user.institutionId());
        List<Course> mine = academics.currentCoursesOfStudent(inst, user.id());
        Map<String, List<AttendanceRecord>> att = attendance.findByStudentId(user.id()).stream()
                .collect(Collectors.groupingBy(r -> r.courseId));
        List<Obj> list = mine.stream().map(c -> academics.attendanceSummary(c, att.getOrDefault(c.id, List.of()), inst.attendanceTarget)).toList();
        int attended = list.stream().mapToInt(s -> (Integer) s.get("attended")).sum();
        int total = list.stream().mapToInt(s -> (Integer) s.get("total")).sum();
        // Remaining classes this term per course, for "classes left" in the simulator.
        LocalDate today = academics.today(inst);
        Map<String, Long> remaining = inst.termEnd == null ? Map.of()
                : academics.occurrences(inst, mine, today.plusDays(1), inst.termEnd).stream()
                    .filter(o -> !"cancelled".equals(o.get("status")))
                    .collect(Collectors.groupingBy(o -> (String) o.get("courseId"), Collectors.counting()));
        list.forEach(o -> o.with("remainingThisTerm", remaining.getOrDefault((String) o.get("courseId"), 0L)));
        return Obj.of().with("target", inst.attendanceTarget).with("attended", attended).with("total", total)
                .with("percent", total == 0 ? 100.0 : AcademicService.round1(attended * 100.0 / total))
                .with("courses", list);
    }

    @GetMapping("/courses/{id}")
    public Obj course(AuthUser user, @PathVariable String id) {
        Course c = requireEnrolled(user, id);
        Institution inst = academics.institution(user.institutionId());
        UserAccount teacher = c.teacherId == null ? null : users.findById(c.teacherId).orElse(null);
        Map<String, PoiEntity> poiMap = academics.poisById(inst.id);
        Map<String, MarkEntry> myMarks = marks.findByStudentId(user.id()).stream()
                .collect(Collectors.toMap(m -> m.assessmentId, Function.identity(), (a, b) -> a));
        List<Obj> weekly = slots.findByCourseId(c.id).stream()
                .sorted(Comparator.comparingInt((ClassSlot s) -> s.weekday).thenComparing(s -> s.start))
                .map(s -> Obj.of().with("weekday", s.weekday).with("start", s.start).with("end", s.end).with("kind", s.kind)
                        .with("poiId", s.poiId).with("room", AcademicService.roomLabel(poiMap.get(s.poiId)))).toList();
        return Obj.of().with("id", c.id).with("code", c.code).with("name", c.name).with("credits", c.credits)
                .with("description", c.description).with("department", c.department)
                .with("teacher", teacher == null ? null : Obj.of().with("name", AcademicService.displayName(teacher))
                        .with("office", teacher.officeLocation).with("department", teacher.department))
                .with("slots", weekly)
                .with("progress", academics.courseProgress(c, assessments.findByCourseIdOrderBySortOrder(c.id), myMarks, academics.scale(inst)))
                .with("attendance", academics.attendanceSummary(c, attendance.findByStudentId(user.id()).stream()
                        .filter(r -> r.courseId.equals(c.id)).toList(), inst.attendanceTarget))
                .with("announcements", announcements.findByCourseIdInOrderByCreatedAtDesc(List.of(c.id)).stream()
                        .map(a -> announcementDto(a, c, null)).toList());
    }

    /** Coursework from every enrolled course, with this student's own completion state. */
    @GetMapping("/coursework")
    public List<Obj> coursework(AuthUser user) {
        Institution inst = academics.institution(user.institutionId());
        return courseworkList(user, academics.currentCoursesOfStudent(inst, user.id()));
    }

    @PutMapping("/coursework/{id}")
    @Transactional
    public Obj setDone(AuthUser user, @PathVariable String id, @RequestBody Map<String, Boolean> body) {
        CourseWork w = work.findById(id).orElseThrow(() -> Http.notFound("Coursework"));
        requireEnrolled(user, w.courseId);
        WorkState s = workStates.findByWorkIdAndStudentId(id, user.id()).orElseGet(() -> {
            WorkState n = new WorkState();
            n.institutionId = user.institutionId();
            n.workId = id;
            n.studentId = user.id();
            return n;
        });
        s.done = Boolean.TRUE.equals(body.get("done"));
        s.doneAt = s.done ? Instant.now() : null;
        workStates.save(s);
        return Obj.of().with("id", id).with("done", s.done);
    }

    @GetMapping("/announcements")
    public List<Obj> announcementsList(AuthUser user) {
        Institution inst = academics.institution(user.institutionId());
        return announcementList(user, academics.currentCoursesOfStudent(inst, user.id()));
    }

    // ---- helpers ------------------------------------------------------------------

    private Course requireEnrolled(AuthUser user, String courseId) {
        Course c = courses.findById(courseId).orElseThrow(() -> Http.notFound("Course"));
        if (!enrollments.existsByCourseIdAndStudentId(courseId, user.id())) throw Http.notFound("Course");
        return c;
    }

    private List<Obj> courseworkList(AuthUser user, List<Course> mine) {
        Map<String, Course> byId = mine.stream().collect(Collectors.toMap(c -> c.id, Function.identity()));
        Map<String, WorkState> states = workStates.findByStudentId(user.id()).stream()
                .collect(Collectors.toMap(s -> s.workId, Function.identity(), (a, b) -> a));
        return work.findByCourseIdInOrderByDueAt(byId.keySet()).stream().map(w -> {
            WorkState s = states.get(w.id);
            Course c = byId.get(w.courseId);
            return Obj.of().with("id", w.id).with("courseId", c.id).with("code", c.code).with("courseName", c.name)
                    .with("type", w.type.name()).with("title", w.title).with("details", w.details)
                    .with("dueAt", w.dueAt == null ? null : w.dueAt.toString()).with("poiId", w.poiId)
                    .with("done", s != null && s.done);
        }).toList();
    }

    /** Mixed "what's due" list for the dashboard: teacher coursework + the student's own tasks. */
    private List<Obj> deadlines(AuthUser user, List<Course> mine, int limit) {
        Instant now = Instant.now();
        List<Obj> out = new ArrayList<>(courseworkList(user, mine).stream()
                .filter(o -> !(Boolean) o.get("done") && o.get("dueAt") != null && Instant.parse((String) o.get("dueAt")).isAfter(now))
                .map(o -> o.with("source", "course")).toList());
        for (PersonalTask t : tasks.findByOwnerIdOrderByDueAt(user.id())) {
            if (t.done || t.dueAt == null || t.dueAt.isBefore(now)) continue;
            out.add(Obj.of().with("id", t.id).with("title", t.title).with("type", "task").with("dueAt", t.dueAt.toString())
                    .with("priority", t.priority.name()).with("source", "personal"));
        }
        out.sort(Comparator.comparing(o -> (String) o.get("dueAt")));
        return out.stream().limit(limit).toList();
    }

    private List<Obj> announcementList(AuthUser user, List<Course> mine) {
        Map<String, Course> byId = mine.stream().collect(Collectors.toMap(c -> c.id, Function.identity()));
        List<Announcement> rows = new ArrayList<>(announcements.findByCourseIdInOrderByCreatedAtDesc(byId.keySet()));
        rows.addAll(announcements.findByInstitutionIdAndCourseIdIsNullOrderByCreatedAtDesc(user.institutionId()));
        Map<String, UserAccount> authors = academics.usersById(rows.stream().map(a -> a.authorId).filter(Objects::nonNull).toList());
        return rows.stream()
                .sorted(Comparator.comparing((Announcement a) -> a.pinned).reversed().thenComparing(a -> a.createdAt, Comparator.reverseOrder()))
                .map(a -> announcementDto(a, a.courseId == null ? null : byId.get(a.courseId), authors.get(a.authorId)))
                .toList();
    }

    static Obj announcementDto(Announcement a, Course c, UserAccount author) {
        return Obj.of().with("id", a.id).with("title", a.title).with("body", a.body).with("pinned", a.pinned)
                .with("createdAt", a.createdAt.toString())
                .with("courseCode", c == null ? null : c.code).with("courseId", c == null ? null : c.id)
                .with("author", AcademicService.displayName(author));
    }

    /** Defaults to the current Monday–Sunday week when no range is given. */
    private LocalDate[] range(Institution inst, String from, String to) {
        LocalDate start = from == null ? edu.campus.navigator.service.AcademicService.mondayOf(academics.today(inst)) : LocalDate.parse(from);
        return new LocalDate[]{start, to == null ? start.plusDays(6) : LocalDate.parse(to)};
    }
}
