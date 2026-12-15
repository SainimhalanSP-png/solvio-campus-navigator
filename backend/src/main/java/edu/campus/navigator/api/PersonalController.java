package edu.campus.navigator.api;

import edu.campus.navigator.domain.Institution;
import edu.campus.navigator.domain.SelfStudy.*;
import edu.campus.navigator.repo.Repositories.*;
import edu.campus.navigator.security.AuthUser;
import edu.campus.navigator.service.AcademicService;
import edu.campus.navigator.service.GradeScale;
import edu.campus.navigator.util.Http;
import edu.campus.navigator.util.Obj;
import java.time.LocalDate;
import java.time.LocalTime;
import java.util.*;
import java.util.stream.Collectors;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

/**
 * The personal side: academics a person records for themselves (courses, marks, attendance counts, weekly
 * classes) plus their grading settings. Only personal accounts can reach this (see AuthInterceptor), and
 * every query is scoped to the caller's own id. Nothing here touches institution data.
 */
@RestController
@RequestMapping("/api/v1/personal")
public class PersonalController {
    private final SelfCourseRepo courses;
    private final SelfAssessmentRepo assessments;
    private final SelfClassRepo classes;
    private final SelfAttendanceDayRepo days;
    private final InstitutionRepo institutions;
    private final AcademicService academics;
    private final PersonalRecordRepo personalRecords;
    private final PersonalRecordsController recordsController;

    public PersonalController(SelfCourseRepo courses, SelfAssessmentRepo assessments, SelfClassRepo classes,
                              SelfAttendanceDayRepo days, InstitutionRepo institutions, AcademicService academics,
                              PersonalRecordRepo personalRecords, PersonalRecordsController recordsController) {
        this.courses = courses; this.assessments = assessments; this.classes = classes; this.days = days;
        this.institutions = institutions; this.academics = academics;
        this.personalRecords = personalRecords; this.recordsController = recordsController;
    }

    // ---- Overview: GPA, terms, courses ---------------------------------------------------

    @GetMapping("/overview")
    public Obj overview(AuthUser user) {
        Institution space = space(user);
        GradeScale scale = academics.scale(space);
        List<SelfCourse> mine = courses.findByOwnerIdOrderByTermOrderAscNameAsc(user.id());
        Map<String, List<SelfAssessment>> marks = assessments.findByOwnerId(user.id()).stream()
                .collect(Collectors.groupingBy(a -> a.courseId));
        Map<String, List<SelfClass>> weekly = classes.findByOwnerId(user.id()).stream()
                .collect(Collectors.groupingBy(c -> c.courseId));
        Map<String, List<SelfAttendanceDay>> logged = days.findByOwnerId(user.id()).stream()
                .collect(Collectors.groupingBy(d -> d.courseId));

        Map<String, List<Obj>> byTerm = new LinkedHashMap<>();
        Map<String, Integer> termOrder = new HashMap<>();
        double allPoints = 0, allCredits = 0, earnedCredits = 0;
        for (SelfCourse c : mine) {
            Obj dto = courseDto(c, marks.getOrDefault(c.id, List.of()), weekly.getOrDefault(c.id, List.of()),
                    logged.getOrDefault(c.id, List.of()), scale, space.attendanceTarget);
            String term = c.termName == null || c.termName.isBlank() ? "Current term" : c.termName;
            byTerm.computeIfAbsent(term, k -> new ArrayList<>()).add(dto);
            termOrder.merge(term, c.termOrder, Math::min);
        }
        List<Obj> terms = new ArrayList<>();
        List<String> order = new ArrayList<>(byTerm.keySet());
        order.sort(Comparator.comparing(termOrder::get));
        for (String t : order) {
            double pts = 0, cr = 0;
            for (Obj c : byTerm.get(t)) {
                if (c.get("points") instanceof Double p) {
                    double credits = (Double) c.get("credits");
                    pts += p * credits; cr += credits;
                    if (p > 0) earnedCredits += credits;
                }
            }
            allPoints += pts; allCredits += cr;
            terms.add(Obj.of().with("name", t).with("order", termOrder.get(t)).with("courses", byTerm.get(t))
                    .with("gpa", cr == 0 ? null : round2(pts / cr)).with("gradedCredits", cr));
        }
        return Obj.of()
                .with("settings", settingsDto(space))
                .with("cgpa", allCredits == 0 ? null : round2(allPoints / allCredits))
                .with("earnedCredits", earnedCredits)
                .with("terms", terms)
                .with("scale", scale.bands().stream().map(b -> Obj.of().with("letter", b.letter()).with("minPercent", b.minPercent())
                        .with("points", b.points())).toList());
    }

    private Obj courseDto(SelfCourse c, List<SelfAssessment> marks, List<SelfClass> weekly, List<SelfAttendanceDay> log,
                          GradeScale scale, double target) {
        double earned = 0, graded = 0, total = 0;
        for (SelfAssessment a : marks) {
            total += a.weight;
            if (a.score != null && a.maxMarks > 0) { earned += a.score / a.maxMarks * a.weight; graded += a.weight; }
        }
        Double percent = graded > 0 ? round2(earned / graded * 100) : null;
        GradeScale.Band band = c.finalGrade != null && !c.finalGrade.isBlank() ? scale.byLetter(c.finalGrade.trim())
                : percent == null ? null : scale.bandFor(percent);

        Obj o = Obj.of().with("id", c.id).with("termName", c.termName).with("termOrder", c.termOrder)
                .with("code", c.code).with("name", c.name).with("credits", c.credits).with("teacher", c.teacher)
                .with("room", c.room).with("color", c.color).with("notes", c.notes).with("finalGrade", c.finalGrade)
                .with("percent", percent).with("gradedWeight", round2(graded)).with("totalWeight", round2(total))
                .with("letter", band == null ? null : band.letter()).with("points", band == null ? null : band.points())
                .with("assessments", marks.stream().sorted(Comparator.comparing((SelfAssessment a) -> a.dueDate == null ? LocalDate.MAX : a.dueDate))
                        .map(PersonalController::assessmentDto).toList())
                .with("classes", weekly.stream().sorted(Comparator.comparing((SelfClass k) -> k.weekday).thenComparing(k -> k.startTime))
                        .map(PersonalController::classDto).toList());
        int attended = c.attended + log.stream().mapToInt(d -> d.attended).sum();
        int held = c.held + log.stream().mapToInt(d -> d.held).sum();
        o.with("attendance", attendance(attended, held, c.remaining, target)
                .with("baseAttended", c.attended).with("baseHeld", c.held)
                .with("log", log.stream().sorted(Comparator.comparing((SelfAttendanceDay d) -> d.classDate).reversed())
                        .map(d -> Obj.of().with("date", d.classDate.toString()).with("held", d.held).with("attended", d.attended)).toList()));
        return o;
    }

    /** Attendance with "how many can I still miss" / "how many in a row do I need", in plain numbers. */
    static Obj attendance(int attended, int held, Integer remaining, double targetPct) {
        double t = Math.max(0.01, Math.min(1, targetPct / 100));
        Double pct = held == 0 ? null : round2(100.0 * attended / held);
        Integer canMiss = null, needInRow = null;
        if (held > 0) {
            if (remaining != null) {
                // With the rest of the term known: misses allowed so the final figure stays on target.
                int finalHeld = held + remaining;
                int mustAttend = (int) Math.ceil(t * finalHeld - attended - 1e-9);
                canMiss = Math.max(0, remaining - Math.max(0, mustAttend));
                if (mustAttend > remaining) needInRow = null; // can't reach the target any more
            } else {
                canMiss = Math.max(0, (int) Math.floor(attended / t - held + 1e-9));
            }
            if (pct != null && pct < targetPct && t < 1) {
                needInRow = (int) Math.ceil((t * held - attended) / (1 - t) - 1e-9);
            }
        }
        return Obj.of().with("attended", attended).with("held", held).with("remaining", remaining).with("percent", pct)
                .with("target", targetPct).with("canMiss", canMiss).with("needInRow", needInRow);
    }

    static Obj assessmentDto(SelfAssessment a) {
        return Obj.of().with("id", a.id).with("courseId", a.courseId).with("name", a.name).with("maxMarks", a.maxMarks)
                .with("weight", a.weight).with("score", a.score).with("dueDate", a.dueDate == null ? null : a.dueDate.toString())
                .with("type", a.type == null ? "other" : a.type).with("submitted", a.submitted);
    }

    static Obj classDto(SelfClass k) {
        return Obj.of().with("id", k.id).with("courseId", k.courseId).with("weekday", k.weekday)
                .with("start", k.startTime).with("end", k.endTime).with("room", k.room).with("kind", k.kind);
    }

    // ---- Courses -----------------------------------------------------------------------

    public record CourseBody(String termName, Integer termOrder, String code, String name, Double credits, String teacher,
                             String room, String color, Integer attended, Integer held, Integer remaining, String finalGrade, String notes) {}

    @PostMapping("/courses")
    @Transactional
    public Obj createCourse(AuthUser user, @RequestBody CourseBody b) {
        SelfCourse c = new SelfCourse();
        c.ownerId = user.id();
        c.institutionId = user.institutionId();
        apply(c, b, true);
        courses.save(c);
        return Obj.of().with("id", c.id);
    }

    @PutMapping("/courses/{id}")
    @Transactional
    public Obj updateCourse(AuthUser user, @PathVariable String id, @RequestBody CourseBody b) {
        SelfCourse c = ownCourse(user, id);
        apply(c, b, false);
        courses.save(c);
        return Obj.of().with("id", c.id);
    }

    private void apply(SelfCourse c, CourseBody b, boolean creating) {
        if (creating || b.name() != null) c.name = Http.required(Http.clip(b.name(), 100), "name");
        if (b.code() != null) c.code = b.code().isBlank() ? null : Http.clip(b.code().trim(), 20);
        if (b.termName() != null) c.termName = Http.clip(b.termName().trim(), 40);
        if (b.termOrder() != null) c.termOrder = Math.max(0, Math.min(99, b.termOrder()));
        if (b.credits() != null) {
            if (b.credits() < 0 || b.credits() > 40) throw Http.bad("Credits must be between 0 and 40");
            c.credits = b.credits();
        }
        if (b.teacher() != null) c.teacher = Http.clip(b.teacher(), 80);
        if (b.room() != null) c.room = Http.clip(b.room(), 60);
        if (b.color() != null && b.color().matches("#[0-9A-Fa-f]{6}")) c.color = b.color();
        if (b.attended() != null) c.attended = Math.max(0, b.attended());
        if (b.held() != null) c.held = Math.max(0, b.held());
        if (c.attended > c.held) throw Http.bad("You can't have attended more classes than were held");
        if (b.remaining() != null) c.remaining = b.remaining() < 0 ? null : b.remaining();
        if (b.finalGrade() != null) c.finalGrade = b.finalGrade().isBlank() ? null : Http.clip(b.finalGrade().trim(), 4);
        if (b.notes() != null) c.notes = Http.clip(b.notes(), 1000);
    }

    @DeleteMapping("/courses/{id}")
    @Transactional
    public void deleteCourse(AuthUser user, @PathVariable String id) {
        SelfCourse c = ownCourse(user, id);
        assessments.deleteAll(assessments.findByCourseId(c.id));
        classes.deleteAll(classes.findByCourseId(c.id));
        days.deleteAll(days.findByCourseId(c.id));
        // Syllabus units, grade targets and other items that belong to this course go with it.
        for (var r : personalRecords.findByOwnerIdAndRefId(user.id(), c.id)) {
            recordsController.deleteTree(user.id(), r.id);
            personalRecords.delete(r);
        }
        courses.delete(c);
    }

    // ---- Attendance, day by day ----------------------------------------------------------

    /**
     * One date's attendance sheet: every course still running, with how many classes it has on that
     * weekday (a starting suggestion) and what was already recorded for the date.
     */
    @GetMapping("/attendance")
    public Obj attendanceDay(AuthUser user, @RequestParam(required = false) String date) {
        Institution space = space(user);
        LocalDate d = date == null || date.isBlank() ? academics.today(space) : LocalDate.parse(date);
        return attendanceSheet(user, space, d);
    }

    /** Every recorded day, for backups: [{date, courseId, held, attended}], oldest first. */
    @GetMapping("/attendance/all")
    public List<Obj> allAttendance(AuthUser user) {
        return days.findByOwnerId(user.id()).stream().sorted(Comparator.comparing((SelfAttendanceDay x) -> x.classDate))
                .map(x -> Obj.of().with("date", x.classDate.toString()).with("courseId", x.courseId).with("held", x.held).with("attended", x.attended))
                .toList();
    }

    private Obj attendanceSheet(AuthUser user, Institution space, LocalDate d) {
        int wd = d.getDayOfWeek().getValue();
        Map<String, Long> scheduled = classes.findByOwnerId(user.id()).stream().filter(k -> k.weekday == wd)
                .collect(Collectors.groupingBy(k -> k.courseId, Collectors.counting()));
        Map<String, SelfAttendanceDay> recorded = days.findByOwnerIdAndClassDate(user.id(), d).stream()
                .collect(Collectors.toMap(x -> x.courseId, x -> x, (a, b) -> a));
        List<SelfCourse> mine = courses.findByOwnerIdOrderByTermOrderAscNameAsc(user.id());
        int latestTerm = mine.stream().mapToInt(c -> c.termOrder).max().orElse(0);
        List<Obj> rows = mine.stream()
                // Running courses: the latest term, anything with classes that day, anything already marked.
                .filter(c -> (c.termOrder == latestTerm && (c.finalGrade == null || c.finalGrade.isBlank()))
                        || scheduled.containsKey(c.id) || recorded.containsKey(c.id))
                .sorted(Comparator.comparing((SelfCourse c) -> scheduled.containsKey(c.id) ? 0 : 1).thenComparing(c -> c.name))
                .map(c -> {
                    SelfAttendanceDay r = recorded.get(c.id);
                    return Obj.of().with("courseId", c.id).with("name", c.name).with("code", c.code).with("color", c.color)
                            .with("scheduled", scheduled.getOrDefault(c.id, 0L).intValue())
                            .with("recorded", r != null)
                            .with("held", r == null ? 0 : r.held).with("attended", r == null ? 0 : r.attended);
                }).toList();
        return Obj.of().with("date", d.toString()).with("weekday", wd).with("today", academics.today(space).toString())
                .with("target", space.attendanceTarget).with("courses", rows);
    }

    public record DayEntry(String courseId, Integer held, Integer attended) {}
    public record DayBody(String date, List<DayEntry> entries) {}

    /**
     * Save one date: for each course, how many classes were held and how many were attended. Held 0 clears
     * the day. Saving the same date again replaces it, so tapping twice never double counts.
     */
    @PutMapping("/attendance")
    @Transactional
    public Obj saveAttendanceDay(AuthUser user, @RequestBody DayBody b) {
        Institution space = space(user);
        if (b.date() == null || b.date().isBlank()) throw Http.bad("Pick a date");
        LocalDate d = LocalDate.parse(b.date());
        if (d.isAfter(academics.today(space))) throw Http.bad("You can't mark attendance for a day that hasn't happened yet");
        if (b.entries() == null || b.entries().isEmpty()) throw Http.bad("Nothing to save");
        if (b.entries().size() > 60) throw Http.bad("Too many courses at once");
        Map<String, SelfAttendanceDay> recorded = days.findByOwnerIdAndClassDate(user.id(), d).stream()
                .collect(Collectors.toMap(x -> x.courseId, x -> x, (x, y) -> x));
        for (DayEntry e : b.entries()) {
            SelfCourse c = ownCourse(user, Http.required(e.courseId(), "courseId"));
            int held = e.held() == null ? 0 : e.held();
            int attended = e.attended() == null ? 0 : e.attended();
            if (held < 0 || held > 12) throw Http.bad("Classes held in a day must be 0–12 (" + c.name + ")");
            if (attended < 0 || attended > held) throw Http.bad("You can't attend more classes than were held (" + c.name + ")");
            SelfAttendanceDay r = recorded.get(c.id);
            int before = r == null ? 0 : r.held;
            if (held == 0) {
                if (r != null) days.delete(r);
            } else {
                if (r == null) {
                    r = new SelfAttendanceDay();
                    r.ownerId = user.id();
                    r.institutionId = user.institutionId();
                    r.courseId = c.id;
                    r.classDate = d;
                }
                r.held = held;
                r.attended = attended;
                days.save(r);
            }
            // "Still to come" counts down as classes are logged, and back up if a day is cleared.
            if (c.remaining != null && held != before) {
                c.remaining = Math.max(0, c.remaining - (held - before));
                courses.save(c);
            }
        }
        return attendanceSheet(user, space, d);
    }

    // ---- Assessments -------------------------------------------------------------------

    public record AssessmentBody(String name, Double maxMarks, Double weight, Double score, Boolean clearScore, String dueDate,
                                 String type, Boolean submitted) {}

    @PostMapping("/courses/{id}/assessments")
    @Transactional
    public Obj addAssessment(AuthUser user, @PathVariable String id, @RequestBody AssessmentBody b) {
        SelfCourse c = ownCourse(user, id);
        SelfAssessment a = new SelfAssessment();
        a.ownerId = user.id();
        a.institutionId = user.institutionId();
        a.courseId = c.id;
        apply(a, b, true);
        assessments.save(a);
        return assessmentDto(a);
    }

    @PutMapping("/assessments/{id}")
    @Transactional
    public Obj updateAssessment(AuthUser user, @PathVariable String id, @RequestBody AssessmentBody b) {
        SelfAssessment a = assessments.findById(id).filter(x -> x.ownerId.equals(user.id())).orElseThrow(() -> Http.notFound("Assessment"));
        apply(a, b, false);
        assessments.save(a);
        return assessmentDto(a);
    }

    private void apply(SelfAssessment a, AssessmentBody b, boolean creating) {
        if (creating || b.name() != null) a.name = Http.required(Http.clip(b.name(), 80), "name");
        if (b.maxMarks() != null) {
            if (b.maxMarks() <= 0 || b.maxMarks() > 10_000) throw Http.bad("Max marks must be above 0");
            a.maxMarks = b.maxMarks();
        }
        if (b.weight() != null) {
            if (b.weight() < 0 || b.weight() > 100) throw Http.bad("Weight is a percentage, 0–100");
            a.weight = b.weight();
        }
        if (Boolean.TRUE.equals(b.clearScore())) a.score = null;
        else if (b.score() != null) {
            if (b.score() < 0 || b.score() > a.maxMarks) throw Http.bad("The mark must be between 0 and " + fmt(a.maxMarks));
            a.score = b.score();
        }
        if (b.dueDate() != null) a.dueDate = b.dueDate().isBlank() ? null : LocalDate.parse(b.dueDate());
        if (b.type() != null) {
            if (!Set.of("exam", "quiz", "assignment", "project", "lab", "other").contains(b.type())) throw Http.bad("Unknown type of assessment");
            a.type = b.type();
        }
        if (b.submitted() != null) a.submitted = b.submitted();
    }

    @DeleteMapping("/assessments/{id}")
    @Transactional
    public void deleteAssessment(AuthUser user, @PathVariable String id) {
        assessments.delete(assessments.findById(id).filter(x -> x.ownerId.equals(user.id())).orElseThrow(() -> Http.notFound("Assessment")));
    }

    // ---- Weekly classes and timetable ---------------------------------------------------

    public record ClassBody(Integer weekday, String start, String end, String room, String kind) {}

    @PostMapping("/courses/{id}/classes")
    @Transactional
    public Obj addClass(AuthUser user, @PathVariable String id, @RequestBody ClassBody b) {
        SelfCourse c = ownCourse(user, id);
        if (b.weekday() == null || b.weekday() < 1 || b.weekday() > 7) throw Http.bad("Pick a day of the week");
        LocalTime s = time(b.start(), "start"), e = time(b.end(), "end");
        if (!e.isAfter(s)) throw Http.bad("The class must end after it starts");
        SelfClass k = new SelfClass();
        k.ownerId = user.id();
        k.institutionId = user.institutionId();
        k.courseId = c.id;
        k.weekday = b.weekday();
        k.startTime = s.toString();
        k.endTime = e.toString();
        k.room = Http.clip(b.room() == null || b.room().isBlank() ? c.room : b.room(), 60);
        k.kind = b.kind() == null || b.kind().isBlank() ? "Lecture" : Http.clip(b.kind(), 20);
        classes.save(k);
        return classDto(k);
    }

    @DeleteMapping("/classes/{id}")
    @Transactional
    public void deleteClass(AuthUser user, @PathVariable String id) {
        classes.delete(classes.findById(id).filter(x -> x.ownerId.equals(user.id())).orElseThrow(() -> Http.notFound("Class")));
    }

    /** Class occurrences between two dates, in the same shape as the institution timetable, so the app reuses its views. */
    @GetMapping("/timetable")
    public List<Obj> timetable(AuthUser user, @RequestParam(required = false) String from, @RequestParam(required = false) String to) {
        Institution space = space(user);
        LocalDate start = from == null ? AcademicService.mondayOf(academics.today(space)) : LocalDate.parse(from);
        LocalDate end = to == null ? start.plusDays(6) : LocalDate.parse(to);
        if (end.isBefore(start) || end.isAfter(start.plusDays(120))) throw Http.bad("Pick a range of up to four months");
        return occurrences(user.id(), start, end);
    }

    /** Also used by the unified calendar and the .ics feed for personal accounts. */
    public List<Obj> occurrences(String ownerId, LocalDate from, LocalDate to) {
        Map<String, SelfCourse> byId = courses.findByOwnerIdOrderByTermOrderAscNameAsc(ownerId).stream()
                .collect(Collectors.toMap(c -> c.id, c -> c));
        List<SelfClass> weekly = classes.findByOwnerId(ownerId);
        List<Obj> out = new ArrayList<>();
        for (LocalDate d = from; !d.isAfter(to); d = d.plusDays(1)) {
            int wd = d.getDayOfWeek().getValue();
            for (SelfClass k : weekly) {
                SelfCourse c = byId.get(k.courseId);
                if (k.weekday != wd || c == null) continue;
                out.add(Obj.of().with("slotId", k.id).with("courseId", c.id).with("code", c.code == null || c.code.isBlank() ? c.name : c.code)
                        .with("subject", c.name).with("date", d.toString()).with("weekday", wd)
                        .with("start", k.startTime).with("end", k.endTime).with("poiId", null)
                        .with("room", k.room).with("mapName", null).with("kind", k.kind).with("status", "scheduled")
                        .with("note", null).with("teacherName", c.teacher).with("teacherOffice", null)
                        .with("color", c.color));
            }
        }
        out.sort(Comparator.comparing((Obj o) -> (String) o.get("date")).thenComparing(o -> (String) o.get("start")));
        return out;
    }

    // ---- Settings ---------------------------------------------------------------------

    public record SettingsBody(String timezone, String gradeScale, Double maxGradePoints, Double attendanceTarget, Integer degreeCredits) {}

    @GetMapping("/settings")
    public Obj settings(AuthUser user) { return settingsDto(space(user)); }

    @PutMapping("/settings")
    @Transactional
    public Obj saveSettings(AuthUser user, @RequestBody SettingsBody b) {
        Institution s = space(user);
        if (b.timezone() != null) s.timezone = InstitutionController.validZone(b.timezone());
        if (b.maxGradePoints() != null) {
            if (b.maxGradePoints() <= 0 || b.maxGradePoints() > 100) throw Http.bad("Top grade points must be above 0");
            s.maxGradePoints = b.maxGradePoints();
        }
        if (b.gradeScale() != null) {
            GradeScale.parse(b.gradeScale(), s.maxGradePoints); // validates
            s.gradeScale = b.gradeScale().strip();
        }
        if (b.attendanceTarget() != null) {
            if (b.attendanceTarget() < 0 || b.attendanceTarget() > 100) throw Http.bad("Attendance target must be 0–100");
            s.attendanceTarget = b.attendanceTarget();
        }
        if (b.degreeCredits() != null) {
            if (b.degreeCredits() < 0 || b.degreeCredits() > 1000) throw Http.bad("Credits for the degree must be 0–1000");
            s.degreeCredits = b.degreeCredits();
        }
        institutions.save(s);
        return settingsDto(s);
    }

    private static Obj settingsDto(Institution s) {
        return Obj.of().with("timezone", s.timezone).with("gradeScale", s.gradeScale).with("maxGradePoints", s.maxGradePoints)
                .with("attendanceTarget", s.attendanceTarget).with("degreeCredits", s.degreeCredits);
    }

    // ---- helpers ----------------------------------------------------------------------

    private Institution space(AuthUser user) {
        Institution s = academics.institution(user.institutionId());
        if (!s.personalSpace) throw Http.forbidden("This area is only for personal accounts");
        return s;
    }

    private SelfCourse ownCourse(AuthUser user, String id) {
        return courses.findById(id).filter(c -> c.ownerId.equals(user.id())).orElseThrow(() -> Http.notFound("Course"));
    }

    private static LocalTime time(String v, String field) {
        try {
            return LocalTime.parse(Http.required(v, field));
        } catch (java.time.format.DateTimeParseException e) {
            throw Http.bad("Times look like 09:30");
        }
    }

    private static double round2(double v) { return Math.round(v * 100) / 100.0; }

    private static String fmt(double v) { return v == Math.rint(v) ? String.valueOf((long) v) : String.valueOf(v); }
}
