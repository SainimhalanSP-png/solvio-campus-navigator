package edu.campus.navigator.service;

import edu.campus.navigator.domain.Academic.*;
import edu.campus.navigator.domain.Enums.AssessmentKind;
import edu.campus.navigator.domain.Enums.ChangeType;
import edu.campus.navigator.domain.Institution;
import edu.campus.navigator.domain.PoiEntity;
import edu.campus.navigator.domain.UserAccount;
import edu.campus.navigator.repo.Repositories.*;
import edu.campus.navigator.util.Http;
import edu.campus.navigator.util.Obj;
import java.time.DayOfWeek;
import java.time.LocalDate;
import java.time.LocalTime;
import java.time.ZoneId;
import java.time.temporal.ChronoUnit;
import java.util.*;
import java.util.function.Function;
import java.util.stream.Collectors;
import org.springframework.stereotype.Service;

/**
 * The academic maths shared by the student and teacher APIs: timetable occurrences (with cancellations,
 * room changes and extra classes), attendance margins, weighted course progress and GPA/CGPA.
 */
@Service
public class AcademicService {
    private final InstitutionRepo institutions;
    private final UserRepo users;
    private final PoiRepo pois;
    private final CourseRepo courses;
    private final EnrollmentRepo enrollments;
    private final SlotRepo slots;
    private final ScheduleChangeRepo changes;
    private final AttendanceRepo attendance;
    private final AssessmentRepo assessments;
    private final MarkRepo marks;

    public AcademicService(InstitutionRepo institutions, UserRepo users, PoiRepo pois, CourseRepo courses,
                           EnrollmentRepo enrollments, SlotRepo slots, ScheduleChangeRepo changes, AttendanceRepo attendance,
                           AssessmentRepo assessments, MarkRepo marks) {
        this.institutions = institutions; this.users = users; this.pois = pois; this.courses = courses;
        this.enrollments = enrollments; this.slots = slots; this.changes = changes; this.attendance = attendance;
        this.assessments = assessments; this.marks = marks;
    }

    // ---- Institution helpers -----------------------------------------------------

    public Institution institution(String id) {
        return institutions.findById(id).orElseThrow(() -> Http.notFound("Institution"));
    }

    public ZoneId zone(Institution inst) {
        try {
            return ZoneId.of(inst.timezone);
        } catch (Exception e) {
            return ZoneId.of("UTC");
        }
    }

    public LocalDate today(Institution inst) { return LocalDate.now(zone(inst)); }

    public GradeScale scale(Institution inst) { return GradeScale.parse(inst.gradeScale, inst.maxGradePoints); }

    public Map<String, UserAccount> usersById(Collection<String> ids) {
        return users.findAllById(new HashSet<>(ids)).stream().collect(Collectors.toMap(u -> u.id, Function.identity()));
    }

    public Map<String, PoiEntity> poisById(String institutionId) {
        return pois.findByInstitutionId(institutionId).stream().collect(Collectors.toMap(p -> p.id, Function.identity()));
    }

    public static String roomLabel(PoiEntity p) {
        if (p == null) return "Room to be announced";
        String room = p.roomNumber != null ? "Room " + p.roomNumber : p.name;
        return p.building == null || p.building.isBlank() ? room : p.building + " · " + room;
    }

    public static String displayName(UserAccount u) {
        if (u == null) return null;
        return u.title != null && !u.title.isBlank() ? u.title + " " + u.name : u.name;
    }

    // ---- Courses -----------------------------------------------------------------

    /** Running courses a student is enrolled in. */
    public List<Course> currentCoursesOfStudent(Institution inst, String studentId) {
        Set<String> ids = enrollments.findByStudentId(studentId).stream().map(e -> e.courseId).collect(Collectors.toSet());
        return courses.findByIdIn(ids).stream()
                .filter(c -> Objects.equals(c.term, inst.currentTermName))
                .sorted(Comparator.comparing(c -> c.code))
                .toList();
    }

    public List<Course> currentCoursesOfTeacher(Institution inst, String teacherId) {
        return courses.findByTeacherIdAndTerm(teacherId, inst.currentTermName).stream()
                .sorted(Comparator.comparing(c -> c.code)).toList();
    }

    // ---- Timetable ---------------------------------------------------------------

    /**
     * Concrete class occurrences between two dates (inclusive), in the institution's timezone. Each weekly
     * slot is expanded inside the term, then cancellations / room changes / reschedules / extra classes for
     * those dates are applied. Saturday and Sunday slots are supported like any other day.
     */
    public List<Obj> occurrences(Institution inst, List<Course> courseList, LocalDate from, LocalDate to) {
        if (courseList.isEmpty() || to.isBefore(from)) return List.of();
        if (ChronoUnit.DAYS.between(from, to) > 120) to = from.plusDays(120);
        Map<String, Course> byId = courseList.stream().collect(Collectors.toMap(c -> c.id, Function.identity()));
        List<ClassSlot> weekly = slots.findByCourseIdIn(byId.keySet());
        Map<String, ScheduleChange> changeBySlotDate = new HashMap<>();
        List<ScheduleChange> extras = new ArrayList<>();
        for (ScheduleChange ch : changes.findByCourseIdInAndDateBetween(byId.keySet(), from, to)) {
            if (ch.type == ChangeType.extra || ch.slotId == null) extras.add(ch);
            else changeBySlotDate.put(ch.slotId + "@" + ch.date, ch);
        }
        Map<String, PoiEntity> poiMap = poisById(inst.id);
        Map<String, UserAccount> teachers = usersById(courseList.stream().map(c -> c.teacherId).filter(Objects::nonNull).toList());

        List<Obj> out = new ArrayList<>();
        for (LocalDate d = from; !d.isAfter(to); d = d.plusDays(1)) {
            if (inst.termStart != null && d.isBefore(inst.termStart)) continue;
            if (inst.termEnd != null && d.isAfter(inst.termEnd)) continue;
            int weekday = d.getDayOfWeek().getValue();
            for (ClassSlot s : weekly) {
                if (s.weekday != weekday) continue;
                Course c = byId.get(s.courseId);
                ScheduleChange ch = changeBySlotDate.get(s.id + "@" + d);
                String status = "scheduled";
                String poiId = s.poiId, start = s.start, end = s.end, note = null;
                if (ch != null) {
                    note = ch.note;
                    switch (ch.type) {
                        case cancelled -> status = "cancelled";
                        case roomChange -> { status = "roomChanged"; if (ch.newPoiId != null) poiId = ch.newPoiId; }
                        case rescheduled -> {
                            status = "rescheduled";
                            if (ch.newStart != null) start = ch.newStart;
                            if (ch.newEnd != null) end = ch.newEnd;
                            if (ch.newPoiId != null) poiId = ch.newPoiId;
                        }
                        default -> {}
                    }
                }
                out.add(occurrence(c, s.id, d, start, end, poiId, s.poiId, s.kind, status, note, poiMap, teachers));
            }
        }
        for (ScheduleChange ch : extras) {
            Course c = byId.get(ch.courseId);
            if (c == null) continue;
            out.add(occurrence(c, ch.slotId, ch.date, ch.newStart, ch.newEnd, ch.newPoiId, null, "Extra class", "extra", ch.note,
                    poiMap, teachers));
        }
        out.sort(Comparator.comparing((Obj o) -> (String) o.get("date")).thenComparing(o -> (String) o.get("start")));
        return out;
    }

    private Obj occurrence(Course c, String slotId, LocalDate date, String start, String end, String poiId, String originalPoiId,
                           String kind, String status, String note, Map<String, PoiEntity> poiMap, Map<String, UserAccount> teachers) {
        PoiEntity poi = poiId == null ? null : poiMap.get(poiId);
        UserAccount t = c.teacherId == null ? null : teachers.get(c.teacherId);
        Obj o = Obj.of()
                .with("slotId", slotId)
                .with("courseId", c.id)
                .with("code", c.code)
                .with("subject", c.name)
                .with("date", date.toString())
                .with("weekday", date.getDayOfWeek().getValue())
                .with("start", start)
                .with("end", end)
                .with("poiId", poiId)
                .with("room", roomLabel(poi))
                .with("mapName", poi == null ? null : poi.name)
                .with("kind", kind == null ? (c.lab ? "Lab" : "Lecture") : kind)
                .with("status", status)
                .with("note", note)
                .with("teacherName", displayName(t))
                .with("teacherOffice", t == null ? null : t.officeLocation);
        if (originalPoiId != null && !originalPoiId.equals(poiId)) {
            o.with("originalRoom", roomLabel(poiMap.get(originalPoiId)));
        }
        return o;
    }

    /** Free periods between today's classes (gaps of 20+ minutes), for the timeline view. */
    public List<Obj> freePeriods(List<Obj> dayOccurrences) {
        List<Obj> active = dayOccurrences.stream().filter(o -> !"cancelled".equals(o.get("status"))).toList();
        List<Obj> out = new ArrayList<>();
        for (int i = 1; i < active.size(); i++) {
            LocalTime prevEnd = LocalTime.parse((String) active.get(i - 1).get("end"));
            LocalTime nextStart = LocalTime.parse((String) active.get(i).get("start"));
            long gap = ChronoUnit.MINUTES.between(prevEnd, nextStart);
            if (gap >= 20) out.add(Obj.of().with("start", prevEnd.toString()).with("end", nextStart.toString()).with("minutes", gap));
        }
        return out;
    }

    // ---- Attendance --------------------------------------------------------------

    public Obj attendanceSummary(Course c, List<AttendanceRecord> records, double target) {
        int total = records.size();
        int attended = (int) records.stream().filter(r -> r.present).count();
        double percent = total == 0 ? 100.0 : attended * 100.0 / total;
        double t = target / 100.0;
        int canMiss = percent >= target ? (int) Math.max(0, Math.floor(attended / t - total)) : 0;
        int needed = percent < target ? (int) Math.max(0, Math.ceil((t * total - attended) / (1 - t))) : 0;
        String status = percent < target ? "critical" : canMiss == 0 ? "doNotMiss" : canMiss <= 2 ? "tight" : "safe";
        List<Obj> history = records.stream()
                .sorted(Comparator.comparing((AttendanceRecord r) -> r.date))
                .map(r -> Obj.of().with("date", r.date.toString()).with("present", r.present))
                .toList();
        return Obj.of()
                .with("courseId", c.id).with("code", c.code).with("name", c.name)
                .with("attended", attended).with("total", total)
                .with("percent", round1(percent)).with("target", target)
                .with("canMiss", canMiss).with("needed", needed).with("status", status)
                .with("history", history);
    }

    // ---- Assessment progress ------------------------------------------------------

    /**
     * Weighted progress for one student in one course. "currentPercent" is the performance so far
     * (earned ÷ weight graded so far); the remaining weight is what the grade predictor lets students play with.
     */
    public Obj courseProgress(Course c, List<Assessment> courseAssessments, Map<String, MarkEntry> studentMarks, GradeScale scale) {
        double earned = 0, gradedWeight = 0, totalWeight = 0;
        double internalEarned = 0, internalWeight = 0, externalEarned = 0, externalWeight = 0;
        List<Obj> comps = new ArrayList<>();
        for (Assessment a : courseAssessments) {
            if (!a.published) continue;
            totalWeight += a.weight;
            if (a.kind == AssessmentKind.internal) internalWeight += a.weight; else externalWeight += a.weight;
            MarkEntry m = studentMarks.get(a.id);
            Obj comp = Obj.of().with("id", a.id).with("name", a.name).with("maxMarks", a.maxMarks).with("weight", a.weight)
                    .with("kind", a.kind.name()).with("date", a.date == null ? null : a.date.toString());
            if (m != null && a.maxMarks > 0) {
                double contribution = m.score / a.maxMarks * a.weight;
                earned += contribution;
                gradedWeight += a.weight;
                if (a.kind == AssessmentKind.internal) internalEarned += contribution; else externalEarned += contribution;
                comp.with("score", m.score).with("contribution", round2(contribution));
            }
            comps.add(comp);
        }
        Double current = gradedWeight > 0 ? earned / gradedWeight * 100 : null;
        Obj o = Obj.of()
                .with("courseId", c.id).with("code", c.code).with("name", c.name).with("credits", c.credits)
                .with("lab", c.lab).with("components", comps)
                .with("earnedWeighted", round2(earned)).with("gradedWeight", round2(gradedWeight)).with("totalWeight", round2(totalWeight))
                .with("internal", Obj.of().with("earned", round2(internalEarned)).with("weight", round2(internalWeight)))
                .with("external", Obj.of().with("earned", round2(externalEarned)).with("weight", round2(externalWeight)));
        if (current != null) {
            GradeScale.Band b = scale.bandFor(current);
            o.with("currentPercent", round1(current)).with("projectedGrade", b.letter()).with("projectedPoints", b.points());
        }
        return o;
    }

    /** Everything the student "Academics" dashboard needs, computed from real rows. */
    public Obj studentAcademics(Institution inst, UserAccount student) {
        GradeScale scale = scale(inst);
        List<Enrollment> mine = enrollments.findByStudentId(student.id);
        Map<String, Course> courseMap = courses.findByIdIn(mine.stream().map(e -> e.courseId).toList()).stream()
                .collect(Collectors.toMap(c -> c.id, Function.identity()));
        Map<String, MarkEntry> markByAssessment = marks.findByStudentId(student.id).stream()
                .collect(Collectors.toMap(m -> m.assessmentId, Function.identity(), (a, b) -> a));
        List<String> currentIds = mine.stream().map(e -> courseMap.get(e.courseId)).filter(Objects::nonNull)
                .filter(c -> Objects.equals(c.term, inst.currentTermName)).map(c -> c.id).toList();
        Map<String, List<Assessment>> assessmentsByCourse = assessments.findByCourseIdIn(currentIds).stream()
                .sorted(Comparator.comparingInt(a -> a.sortOrder))
                .collect(Collectors.groupingBy(a -> a.courseId, LinkedHashMap::new, Collectors.toList()));
        Map<String, List<AttendanceRecord>> attendanceByCourse = attendance.findByStudentId(student.id).stream()
                .collect(Collectors.groupingBy(r -> r.courseId));

        // Per-semester aggregation.
        record Sem(int number, String term) {}
        Map<Sem, double[]> semAgg = new TreeMap<>(Comparator.comparingInt(Sem::number)); // [pointsxCredits, credits, estimated?]
        Map<String, Integer> distribution = new LinkedHashMap<>();
        for (GradeScale.Band b : scale.bands()) distribution.put(b.letter(), 0);
        double earnedCredits = 0, completedPointCredits = 0, completedCredits = 0, inProgressCredits = 0;
        List<Obj> current = new ArrayList<>();

        for (Enrollment e : mine) {
            Course c = courseMap.get(e.courseId);
            if (c == null) continue;
            Sem sem = new Sem(c.semesterNumber, c.term);
            double[] agg = semAgg.computeIfAbsent(sem, k -> new double[3]);
            if (e.finalGrade != null) {
                double pts = e.finalPoints != null ? e.finalPoints
                        : Optional.ofNullable(scale.byLetter(e.finalGrade)).map(GradeScale.Band::points).orElse(0.0);
                agg[0] += pts * c.credits;
                agg[1] += c.credits;
                completedPointCredits += pts * c.credits;
                completedCredits += c.credits;
                if (pts > 0) earnedCredits += c.credits;
                distribution.merge(e.finalGrade, 1, Integer::sum);
            } else if (Objects.equals(c.term, inst.currentTermName)) {
                inProgressCredits += c.credits;
                Obj prog = courseProgress(c, assessmentsByCourse.getOrDefault(c.id, List.of()), markByAssessment, scale);
                prog.with("attendance", attendanceSummary(c, attendanceByCourse.getOrDefault(c.id, List.of()), inst.attendanceTarget));
                current.add(prog);
                Object pts = prog.get("projectedPoints");
                if (pts instanceof Double p) {
                    agg[0] += p * c.credits;
                    agg[1] += c.credits;
                    agg[2] = 1;
                }
            }
        }

        List<Obj> semesters = new ArrayList<>();
        for (var entry : semAgg.entrySet()) {
            double[] a = entry.getValue();
            if (a[1] == 0) continue;
            semesters.add(Obj.of().with("number", entry.getKey().number()).with("term", entry.getKey().term())
                    .with("sgpa", round2(a[0] / a[1])).with("credits", a[1]).with("estimated", a[2] == 1));
        }
        Double cgpa = completedCredits > 0 ? round2(completedPointCredits / completedCredits) : null;
        double projNum = completedPointCredits, projDen = completedCredits;
        for (Obj o : current) {
            if (o.get("projectedPoints") instanceof Double p) {
                projNum += p * ((Number) o.get("credits")).doubleValue();
                projDen += ((Number) o.get("credits")).doubleValue();
            }
        }
        List<Obj> scaleOut = scale.bands().stream()
                .map(b -> Obj.of().with("letter", b.letter()).with("minPercent", b.minPercent()).with("points", b.points())).toList();
        return Obj.of()
                .with("term", inst.currentTermName)
                .with("cgpa", cgpa)
                .with("projectedCgpa", projDen > 0 ? round2(projNum / projDen) : null)
                .with("maxPoints", scale.maxPoints())
                .with("creditsEarned", earnedCredits)
                .with("creditsInProgress", inProgressCredits)
                .with("creditsRequired", inst.degreeCredits)
                .with("attendanceTarget", inst.attendanceTarget)
                .with("semesters", semesters)
                .with("gradeDistribution", distribution)
                .with("scale", scaleOut)
                .with("courses", current);
    }

    public static double round1(double v) { return Math.round(v * 10.0) / 10.0; }

    public static double round2(double v) { return Math.round(v * 100.0) / 100.0; }

    public static LocalDate mondayOf(LocalDate d) { return d.with(DayOfWeek.MONDAY); }
}
