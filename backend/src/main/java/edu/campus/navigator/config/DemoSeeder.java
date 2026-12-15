package edu.campus.navigator.config;

import edu.campus.navigator.api.AuthController;
import edu.campus.navigator.domain.*;
import edu.campus.navigator.domain.Academic.*;
import edu.campus.navigator.domain.CampusInfo.*;
import edu.campus.navigator.domain.Community.*;
import edu.campus.navigator.domain.Enums.*;
import edu.campus.navigator.domain.Personal.*;
import edu.campus.navigator.repo.Repositories.*;
import edu.campus.navigator.service.AcademicService;
import edu.campus.navigator.service.GradeScale;
import edu.campus.navigator.util.Obj;
import java.time.*;
import java.util.*;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.CommandLineRunner;
import org.springframework.context.ApplicationContext;
import org.springframework.stereotype.Component;
import org.springframework.transaction.annotation.Transactional;

/**
 * TEST DATA ONLY. Runs only with the "demo" profile (its own database in ./data-demo), which the automated
 * checks in scripts/ use. Never enabled on a normal or production server.
 *
 * Seeds one fictional institution ("Northfield Institute of Technology") on an empty database so the app
 * can be tried end-to-end. Everything is made up: names, numbers, links. Demo sign-ins are listed in SETUP.md.
 * Timetables are generated relative to today, in this server's timezone, so the demo always looks "live".
 */
@Component
@org.springframework.context.annotation.Profile("demo")
public class DemoSeeder implements CommandLineRunner {
    private static final Logger log = LoggerFactory.getLogger(DemoSeeder.class);
    public static final String DEMO_PASSWORD = "demo1234";

    private final ApplicationContext ctx;
    private final boolean enabled;
    private final Random rnd = new Random(42);

    // Map building blocks.
    private final Map<String, NodeEntity> nodeMap = new LinkedHashMap<>();
    private final List<EdgeEntity> edgeList = new ArrayList<>();
    private final List<PoiEntity> poiList = new ArrayList<>();
    private String inst;

    public DemoSeeder(ApplicationContext ctx, @Value("${campus.seed-demo}") boolean enabled) {
        this.ctx = ctx;
        this.enabled = enabled;
    }

    private <T> T repo(Class<T> type) { return ctx.getBean(type); }

    @Override
    @Transactional
    public void run(String... args) {
        if (!enabled) return;
        if (repo(InstitutionRepo.class).findFirstByName("Northfield Institute of Technology").isPresent()) {
            upgradeDemo();
            return;
        }
        log.info("Empty database: seeding the Northfield demo institution…");
        seed();
        upgradeDemo();
        log.info("Demo data ready. Sign in with student@demo.edu / teacher@demo.edu / admin@demo.edu (password: {}).", DEMO_PASSWORD);
    }

    /**
     * Brings a demo database made by an older version up to date (idempotent): directory fields and the
     * email-domain rule on Northfield, and a demo personal account with its own courses.
     */
    private void upgradeDemo() {
        InstitutionRepo institutions = repo(InstitutionRepo.class);
        institutions.findAll().stream().filter(x -> "Northfield Institute of Technology".equals(x.name)).findFirst().ifPresent(n -> {
            boolean changed = false;
            if (n.region == null) { n.region = "Demo Region"; changed = true; }
            if (n.emailDomains == null) { n.emailDomains = "demo.edu"; changed = true; }
            if (n.loginWith == null) { n.loginWith = "email"; changed = true; }
            if (changed) institutions.save(n);
        });
        UserRepo users = repo(UserRepo.class);
        if (users.findFirstByRoleAndEmailIgnoreCase(Role.personal, "personal@demo.edu").isPresent()) return;

        Institution space = new Institution();
        space.personalSpace = true;
        space.name = "Personal";
        space.timezone = ZoneId.systemDefault().getId();
        space.openStudentSignup = false;
        institutions.save(space);
        UserAccount p = new UserAccount();
        p.institutionId = space.id;
        p.role = Role.personal;
        p.name = "Sam Rivera";
        p.email = "personal@demo.edu";
        p.passwordHash = AuthController.ENCODER.encode(DEMO_PASSWORD);
        p.avatarColor = "#6B705C";
        p.calendarToken = AuthController.randomToken();
        users.save(p);

        SelfCourseRepo courses = repo(SelfCourseRepo.class);
        SelfAssessmentRepo marks = repo(SelfAssessmentRepo.class);
        SelfClassRepo classes = repo(SelfClassRepo.class);
        Object[][] past = {
                {"Semester 1", 1, "MA101", "Calculus I", 4.0, "A"}, {"Semester 1", 1, "PH101", "Physics I", 4.0, "B+"},
                {"Semester 1", 1, "CS100", "Intro to Programming", 3.0, "A+"},
                {"Semester 2", 2, "MA102", "Calculus II", 4.0, "B+"}, {"Semester 2", 2, "CS102", "Data Structures", 4.0, "A"},
                {"Semester 2", 2, "EN101", "Technical Writing", 2.0, "A"}};
        for (Object[] r : past) {
            SelfStudy.SelfCourse c = selfCourse(p, space, (String) r[0], (Integer) r[1], (String) r[2], (String) r[3], (Double) r[4]);
            c.finalGrade = (String) r[5];
            c.attended = 40; c.held = 44;
            courses.save(c);
        }
        Object[][] now = {
                {"CS201", "Algorithms", 4.0, "#3D5A80", 22, 26, 18, new int[][]{{1, 9, 0}, {3, 9, 0}}},
                {"MA201", "Linear Algebra", 3.0, "#A0522D", 17, 24, 18, new int[][]{{2, 11, 0}, {4, 11, 0}}},
                {"CS205", "Databases", 4.0, "#2E7D5B", 25, 26, 18, new int[][]{{1, 14, 0}, {5, 10, 0}}}};
        for (Object[] r : now) {
            SelfStudy.SelfCourse c = selfCourse(p, space, "Semester 3", 3, (String) r[0], (String) r[1], (Double) r[2]);
            c.color = (String) r[3]; c.attended = (Integer) r[4]; c.held = (Integer) r[5]; c.remaining = (Integer) r[6];
            c.teacher = "Course tutor";
            courses.save(c);
            for (int[] slot : (int[][]) r[7]) {
                SelfStudy.SelfClass k = new SelfStudy.SelfClass();
                k.ownerId = p.id; k.institutionId = space.id; k.courseId = c.id; k.weekday = slot[0];
                k.startTime = LocalTime.of(slot[1], slot[2]).toString(); k.endTime = LocalTime.of(slot[1] + 1, slot[2]).toString();
                k.room = "Room " + (100 + slot[0] * 10 + slot[1]);
                classes.save(k);
            }
            String[][] parts = {{"Quiz 1", "20", "10"}, {"Midterm", "50", "30"}, {"Assignment", "25", "20"}, {"Final exam", "100", "40"}};
            double[] scores = {16, 39, 21};
            for (int j = 0; j < parts.length; j++) {
                SelfStudy.SelfAssessment a = new SelfStudy.SelfAssessment();
                a.ownerId = p.id; a.institutionId = space.id; a.courseId = c.id; a.name = parts[j][0];
                a.maxMarks = Double.parseDouble(parts[j][1]); a.weight = Double.parseDouble(parts[j][2]);
                a.score = j < 3 ? Math.min(a.maxMarks, scores[j] * (c.code.equals("MA201") ? 0.85 : 1)) : null;
                a.dueDate = LocalDate.now().plusDays(j < 3 ? -40 + j * 15 : 30);
                marks.save(a);
            }
        }
        log.info("Demo personal account ready: personal@demo.edu");
    }

    private static SelfStudy.SelfCourse selfCourse(UserAccount p, Institution space, String term, int order, String code, String name, double credits) {
        SelfStudy.SelfCourse c = new SelfStudy.SelfCourse();
        c.ownerId = p.id; c.institutionId = space.id; c.termName = term; c.termOrder = order;
        c.code = code; c.name = name; c.credits = credits;
        return c;
    }

    // =========================================================================================
    // Institution & people
    // =========================================================================================

    private void seed() {
        ZoneId zone = ZoneId.systemDefault();
        LocalDate today = LocalDate.now(zone);
        int half = today.getMonthValue() >= 7 ? 2 : 1;
        String[] terms = new String[5]; // index 0 = semester 1 … 4 = current (semester 5)
        int y = today.getYear(), h = half;
        for (int i = 4; i >= 0; i--) {
            terms[i] = y + " · Term " + h;
            if (h == 1) { h = 2; y--; } else h = 1;
        }

        Institution i = new Institution();
        i.name = "Northfield Institute of Technology";
        i.shortName = "Northfield";
        i.city = "Northfield";
        i.country = "Demo";
        i.timezone = zone.getId();
        i.attendanceTarget = 75;
        i.maxGradePoints = 10;
        i.degreeCredits = 160;
        i.currentTermName = terms[4];
        i.termStart = AcademicService.mondayOf(today).minusWeeks(9);
        i.termEnd = today.plusWeeks(6);
        i.boundsMinX = -10; i.boundsMinY = -10; i.boundsMaxX = 155; i.boundsMaxY = 85;
        i.openStudentSignup = true;
        i.studentJoinCode = "S-NORTH-2026";
        i.teacherJoinCode = "T-NORTH-STAFF";
        repo(InstitutionRepo.class).save(i);
        inst = i.id;

        buildCampus();

        UserRepo users = repo(UserRepo.class);
        UserAccount admin = user(Role.admin, "Campus Admin", "admin@demo.edu", null, null);
        admin.title = null;
        users.save(admin);

        UserAccount okafor = teacher("Maya Okafor", "teacher@demo.edu", "Dr.", "Computer Science", "Science Block 305");
        UserAccount mehta = teacher("Arjun Mehta", "arjun.mehta@demo.edu", "Dr.", "Computer Science", "Engineering Hall, 2nd floor");
        UserAccount reyes = teacher("Daniel Reyes", "daniel.reyes@demo.edu", "Prof.", "Mathematics", "Science Block 305");
        UserAccount fischer = teacher("Lena Fischer", "lena.fischer@demo.edu", "Dr.", "Physics", "Science Block, ground floor");
        UserAccount lindqvist = teacher("Sofia Lindqvist", "sofia.lindqvist@demo.edu", "Ms.", "Humanities", "Student Centre 1st floor");
        List<UserAccount> teachers = List.of(okafor, mehta, reyes, fischer, lindqvist);
        users.saveAll(teachers);

        String[] names = {"Alex Morgan", "Priya Nair", "Mateo García", "Aisha Bello", "Liam O'Connor", "Mei Chen", "Noah Schmidt",
                "Fatima Haddad", "Lucas Silva", "Hana Sato", "Omar Farouk", "Emma Johansson", "Ravi Kumar", "Chloé Martin",
                "Kwame Mensah", "Sara Rossi", "Daniel Kim", "Amara Okeke", "Jonas Weber", "Leila Ahmadi", "Ethan Brooks",
                "Yuki Tanaka", "Isabel Costa", "Tomás Novak"};
        List<UserAccount> students = new ArrayList<>();
        Map<String, Double> skill = new HashMap<>(), presence = new HashMap<>();
        for (int k = 0; k < names.length; k++) {
            String email = k == 0 ? "student@demo.edu" : k == 1 ? "student2@demo.edu"
                    : names[k].toLowerCase(Locale.ROOT).replaceAll("[^a-z ]", "").replace(' ', '.') + "@demo.edu";
            UserAccount s = user(Role.student, names[k], email, k % 6 == 5 ? "Electrical Engineering" : "Computer Science",
                    String.format("NF23%s%03d", k % 6 == 5 ? "EE" : "CS", k + 1));
            s.year = 3;
            s.semester = 5;
            students.add(s);
        }
        users.saveAll(students);
        for (int k = 0; k < students.size(); k++) {
            skill.put(students.get(k).id, k == 0 ? 0.82 : 0.55 + rnd.nextDouble() * 0.38);
            presence.put(students.get(k).id, k == 0 ? 0.9 : 0.68 + rnd.nextDouble() * 0.29);
        }
        UserAccount alex = students.get(0), priya = students.get(1), mateo = students.get(2);

        // ---- Past semesters with final grades ----------------------------------------------
        GradeScale scale = GradeScale.parse(i.gradeScale, i.maxGradePoints);
        String[][][] past = {
                {{"MA101", "Calculus I", "4", "reyes"}, {"PH101", "Physics I", "4", "fischer"}, {"CS101", "Programming Fundamentals", "4", "okafor"},
                        {"HU101", "Academic Writing", "2", "lindqvist"}, {"EE101", "Basic Electrical Engineering", "3", "mehta"}},
                {{"MA102", "Linear Algebra", "4", "reyes"}, {"CS102", "Object-Oriented Programming", "4", "okafor"}, {"CS110", "Digital Logic", "3", "mehta"},
                        {"HU102", "Ethics and Society", "2", "lindqvist"}, {"PH102", "Physics II", "3", "fischer"}},
                {{"CS201", "Data Structures", "4", "okafor"}, {"MA201", "Discrete Mathematics", "4", "reyes"}, {"CS203", "Computer Organisation", "3", "mehta"},
                        {"CS205", "Web Development", "3", "okafor"}, {"HU201", "Principles of Economics", "2", "lindqvist"}},
                {{"CS204", "Software Engineering", "4", "okafor"}, {"CS206", "Theory of Computation", "3", "reyes"}, {"MA202", "Numerical Methods", "3", "reyes"},
                        {"CS208", "Computer Networks", "4", "mehta"}, {"CS210", "Mini Project", "2", "mehta"}}};
        Map<String, UserAccount> byKey = Map.of("okafor", okafor, "mehta", mehta, "reyes", reyes, "fischer", fischer, "lindqvist", lindqvist);
        CourseRepo courses = repo(CourseRepo.class);
        EnrollmentRepo enrollments = repo(EnrollmentRepo.class);
        for (int sem = 0; sem < past.length; sem++) {
            for (String[] c : past[sem]) {
                Course course = course(c[0], c[1], Double.parseDouble(c[2]), byKey.get(c[3]), terms[sem], sem + 1, false);
                courses.save(course);
                for (UserAccount s : students) {
                    double pct = clamp(skill.get(s.id) * 100 + rnd.nextGaussian() * 7, 38, 98);
                    var band = scale.bandFor(pct);
                    Enrollment e = enrollment(course, s);
                    e.finalPercent = AcademicService.round1(pct);
                    e.finalGrade = band.letter();
                    e.finalPoints = band.points();
                    enrollments.save(e);
                }
            }
        }

        // ---- Current term ------------------------------------------------------------------
        Course cs301 = course("CS301", "Algorithms", 4, okafor, terms[4], 5, false);
        Course cs305 = course("CS305", "Database Systems", 4, mehta, terms[4], 5, false);
        Course cs307 = course("CS307", "Operating Systems Lab", 2, mehta, terms[4], 5, true);
        Course ma301 = course("MA301", "Probability and Statistics", 3, reyes, terms[4], 5, false);
        Course ph210 = course("PH210", "Applied Physics", 3, fischer, terms[4], 5, false);
        Course hu220 = course("HU220", "Technical Communication", 2, lindqvist, terms[4], 5, false);
        // A first-year course of Dr. Okafor's that the demo students are NOT in (shows teachers only see their own classes).
        Course cs101 = course("CS101", "Programming Fundamentals", 4, okafor, terms[4], 1, false);
        cs301.description = "Design and analysis of algorithms: divide and conquer, greedy methods, dynamic programming, graphs.";
        cs305.description = "Relational modelling, SQL, normalisation, transactions and indexing, with a term project.";
        List<Course> current = List.of(cs301, cs305, cs307, ma301, ph210, hu220);
        courses.saveAll(current);
        courses.save(cs101);
        for (Course c : current) for (UserAccount s : students) enrollments.save(enrollment(c, s));
        List<UserAccount> firstYears = new ArrayList<>();
        for (String n : List.of("Zoe Adams", "Kenji Watanabe", "Nadia Petrova", "Samuel Osei", "Lina Haddad", "Marco Bianchi")) {
            UserAccount s = user(Role.student, n, n.toLowerCase(Locale.ROOT).replace(' ', '.') + "@demo.edu", "Computer Science",
                    "NF26CS" + (100 + firstYears.size()));
            s.year = 1;
            s.semester = 1;
            firstYears.add(s);
        }
        users.saveAll(firstYears);
        for (UserAccount s : firstYears) enrollments.save(enrollment(cs101, s));

        SlotRepo slots = repo(SlotRepo.class);
        List<ClassSlot> slotList = new ArrayList<>(List.of(
                slot(cs301, 1, "09:00", "10:00", "sci-201", "Lecture"), slot(ma301, 1, "10:15", "11:15", "sci-101", "Lecture"),
                slot(cs305, 1, "13:00", "14:00", "sci-102", "Lecture"),
                slot(ph210, 2, "09:00", "10:00", "eng-e101", "Lecture"), slot(cs301, 2, "11:00", "12:00", "sci-201", "Lecture"),
                slot(hu220, 2, "14:00", "15:00", "sci-203", "Seminar"),
                slot(cs305, 3, "09:00", "10:00", "sci-102", "Lecture"), slot(cs307, 3, "10:15", "12:15", "sci-301", "Lab"),
                slot(ma301, 3, "14:00", "15:00", "sci-101", "Lecture"),
                slot(cs301, 4, "09:00", "10:00", "sci-201", "Tutorial"), slot(ph210, 4, "10:15", "11:15", "sci-g04", "Lab"),
                slot(cs305, 4, "13:00", "14:00", "sci-301", "Lab"),
                slot(ma301, 5, "09:00", "10:00", "sci-101", "Tutorial"), slot(hu220, 5, "11:00", "12:00", "sci-203", "Seminar"),
                slot(cs307, 5, "14:00", "16:00", "sci-302", "Lab"),
                slot(ph210, 6, "09:30", "10:30", "sci-204", "Tutorial"),
                slot(cs101, 1, "11:30", "12:30", "eng-e102", "Lecture"), slot(cs101, 3, "13:00", "14:00", "eng-e102", "Lecture"),
                slot(cs101, 5, "10:15", "12:15", "sci-302", "Lab")));
        slots.saveAll(slotList);

        // Schedule changes: one past cancellation, upcoming room change, cancellation and an extra class.
        ScheduleChangeRepo changes = repo(ScheduleChangeRepo.class);
        ClassSlot ma301Wed = slotList.get(8), cs301Mon = slotList.get(0), hu220Fri = slotList.get(13);
        changes.save(change(ma301, ma301Wed, previous(today, 3).minusWeeks(1), ChangeType.cancelled, null, null, null,
                "Prof. Reyes was away; material covered in the next tutorial.", reyes));
        changes.save(change(cs301, cs301Mon, next(today, 1), ChangeType.roomChange, "sci-203", null, null,
                "Projector repair in 201 — we're in the seminar room this time.", okafor));
        changes.save(change(hu220, hu220Fri, next(today, 5), ChangeType.cancelled, null, null, null,
                "I'm at a conference. Use the hour to work on your report draft.", lindqvist));
        changes.save(change(cs305, null, next(today, 6), ChangeType.extra, "sci-301", "11:00", "12:30",
                "Optional revision session for the project milestone.", mehta));

        // Attendance for every occurrence that already happened.
        AttendanceRepo attendance = repo(AttendanceRepo.class);
        AcademicService academics = repo(AcademicService.class);
        changes.flush();
        List<AttendanceRecord> records = new ArrayList<>();
        for (Obj o : academics.occurrences(i, current, i.termStart, today.minusDays(1))) {
            if ("cancelled".equals(o.get("status")) || o.get("slotId") == null) continue;
            LocalDate d = LocalDate.parse((String) o.get("date"));
            String courseId = (String) o.get("courseId");
            for (UserAccount s : students) {
                double p = presence.get(s.id);
                if (s == alex && courseId.equals(ph210.id)) p = 0.74; // Alex's one "tight" subject
                AttendanceRecord r = new AttendanceRecord();
                r.institutionId = inst;
                r.courseId = courseId;
                r.slotId = (String) o.get("slotId");
                r.date = d;
                r.studentId = s.id;
                r.present = rnd.nextDouble() < p;
                r.markedBy = courses.findById(courseId).map(c -> c.teacherId).orElse(null);
                records.add(r);
            }
        }
        attendance.saveAll(records);

        // Assessments and marks.
        AssessmentRepo assessments = repo(AssessmentRepo.class);
        MarkRepo marks = repo(MarkRepo.class);
        for (Course c : current) {
            List<Assessment> list = List.of(
                    assessment(c, "Quiz 1", 20, 10, AssessmentKind.internal, i.termStart.plusWeeks(3), 0),
                    assessment(c, "Mid-term exam", 50, 25, AssessmentKind.internal, i.termStart.plusWeeks(6), 1),
                    assessment(c, c.lab ? "Lab record" : "Assignment", 30, 15, AssessmentKind.internal, i.termStart.plusWeeks(8), 2),
                    assessment(c, "Quiz 2", 20, 10, AssessmentKind.internal, today.plusDays(5), 3),
                    assessment(c, "End-term exam", 100, 40, AssessmentKind.external, i.termEnd.minusDays(4), 4));
            assessments.saveAll(list);
            for (Assessment a : list.subList(0, 3)) {
                for (UserAccount s : students) {
                    double pct = clamp(skill.get(s.id) + rnd.nextGaussian() * 0.08, 0.3, 1.0);
                    MarkEntry m = new MarkEntry();
                    m.institutionId = inst;
                    m.assessmentId = a.id;
                    m.courseId = c.id;
                    m.studentId = s.id;
                    m.score = Math.round(pct * a.maxMarks * 2) / 2.0;
                    m.enteredBy = c.teacherId;
                    m.updatedAt = Instant.now();
                    marks.save(m);
                }
            }
        }

        // Coursework.
        CourseWorkRepo work = repo(CourseWorkRepo.class);
        CourseWork pastWork = work(cs305, WorkType.assignment, "ER diagram exercise", "Model the library system from the brief.", at(today.minusDays(6), "17:00", zone), null);
        work.saveAll(List.of(pastWork,
                work(cs301, WorkType.assignment, "Problem set 4 — greedy algorithms", "Questions 1–6. Show your proofs of correctness.", at(today.plusDays(3), "17:00", zone), null),
                work(cs305, WorkType.project, "Project milestone 2 — schema & queries", "Normalised schema, 10 queries, short report.", at(today.plusDays(9), "23:59", zone), null),
                work(ma301, WorkType.quiz, "Quiz 2 — distributions", "Covers weeks 6–9. Calculators allowed.", at(today.plusDays(5), "09:00", zone), "sci-101"),
                work(ph210, WorkType.practical, "Lab record submission", "Experiments 4–6, signed by the lab assistant.", at(today.plusDays(2), "16:00", zone), "sci-g04"),
                work(hu220, WorkType.assignment, "Technical report — first draft", "1,500 words. Use the template on the course page.", at(today.plusDays(12), "23:59", zone), null),
                work(cs301, WorkType.exam, "End-term exam", "Closed book. Bring your student ID.", at(i.termEnd.minusDays(4), "10:00", zone), "aud-main"),
                work(cs101, WorkType.assignment, "Lab 7 — loops and arrays", "First-year lab exercise.", at(today.plusDays(4), "17:00", zone), null)));
        WorkState ws = new WorkState();
        ws.institutionId = inst; ws.workId = pastWork.id; ws.studentId = alex.id; ws.done = true; ws.doneAt = Instant.now().minus(Duration.ofDays(7));
        repo(WorkStateRepo.class).save(ws);

        // Announcements.
        AnnouncementRepo ann = repo(AnnouncementRepo.class);
        ann.save(announcement(cs301.id, okafor, "Problem set 4 is out", "It's on greedy algorithms. Office hours this week: Wednesday 15:00–16:00 in Science Block 305.", false));
        ann.save(announcement(cs305.id, mehta, "Milestone 2 rubric", "The marking rubric for milestone 2 is now on the course page. Teams of up to 3.", true));
        ann.save(announcement(null, admin, "Library hours extended for exams", "From next week the library stays open until 23:00 on weekdays.", true));
        ann.save(announcement(null, admin, "Network maintenance on Saturday", "Campus Wi-Fi may drop briefly between 07:00 and 09:00.", false));

        seedCampusLife(zone, today, admin, okafor, mehta, students, alex, priya, mateo, cs301, cs305);
        seedPersonal(zone, today, alex, okafor, cs301, cs305, ma301);
    }

    private UserAccount user(Role role, String name, String email, String department, String number) {
        UserAccount u = new UserAccount();
        u.institutionId = inst;
        u.role = role;
        u.name = name;
        u.email = email;
        u.passwordHash = AuthController.ENCODER.encode(DEMO_PASSWORD);
        u.department = department;
        u.memberNumber = number;
        String[] colors = {"#2F6B5E", "#7A4E2D", "#3D5A80", "#8E3B46", "#5B5F97", "#6B705C", "#A0522D", "#33658A"};
        u.avatarColor = colors[Math.floorMod(name.hashCode(), colors.length)];
        u.calendarToken = UUID.randomUUID().toString().replace("-", "");
        return u;
    }

    private UserAccount teacher(String name, String email, String title, String dept, String office) {
        UserAccount t = user(Role.teacher, name, email, dept, "STF-" + (1000 + Math.floorMod(name.hashCode(), 9000)));
        t.title = title;
        t.officeLocation = office;
        return t;
    }

    private Course course(String code, String name, double credits, UserAccount teacher, String term, int sem, boolean lab) {
        Course c = new Course();
        c.institutionId = inst; c.code = code; c.name = name; c.credits = credits; c.teacherId = teacher.id;
        c.department = teacher.department; c.term = term; c.semesterNumber = sem; c.lab = lab;
        return c;
    }

    private Enrollment enrollment(Course c, UserAccount s) {
        Enrollment e = new Enrollment();
        e.institutionId = inst; e.courseId = c.id; e.studentId = s.id;
        return e;
    }

    private ClassSlot slot(Course c, int weekday, String start, String end, String poiId, String kind) {
        ClassSlot s = new ClassSlot();
        s.institutionId = inst; s.courseId = c.id; s.weekday = weekday; s.start = start; s.end = end; s.poiId = poiId; s.kind = kind;
        return s;
    }

    private ScheduleChange change(Course c, ClassSlot s, LocalDate date, ChangeType type, String newPoi, String newStart, String newEnd,
                                  String note, UserAccount by) {
        ScheduleChange ch = new ScheduleChange();
        ch.institutionId = inst; ch.courseId = c.id; ch.slotId = s == null ? null : s.id; ch.date = date; ch.type = type;
        ch.newPoiId = newPoi; ch.newStart = newStart; ch.newEnd = newEnd; ch.note = note; ch.createdBy = by.id;
        return ch;
    }

    private Assessment assessment(Course c, String name, double max, double weight, AssessmentKind kind, LocalDate date, int order) {
        Assessment a = new Assessment();
        a.institutionId = inst; a.courseId = c.id; a.name = name; a.maxMarks = max; a.weight = weight; a.kind = kind; a.date = date;
        a.sortOrder = order;
        return a;
    }

    private CourseWork work(Course c, WorkType type, String title, String details, Instant due, String poiId) {
        CourseWork w = new CourseWork();
        w.institutionId = inst; w.courseId = c.id; w.type = type; w.title = title; w.details = details; w.dueAt = due; w.poiId = poiId;
        w.createdBy = c.teacherId;
        return w;
    }

    private Announcement announcement(String courseId, UserAccount author, String title, String body, boolean pinned) {
        Announcement a = new Announcement();
        a.institutionId = inst; a.courseId = courseId; a.authorId = author.id; a.title = title; a.body = body; a.pinned = pinned;
        return a;
    }

    // =========================================================================================
    // Community, transport, safety
    // =========================================================================================

    private void seedCampusLife(ZoneId zone, LocalDate today, UserAccount admin, UserAccount okafor, UserAccount mehta,
                                List<UserAccount> students, UserAccount alex, UserAccount priya, UserAccount mateo, Course cs301, Course cs305) {
        PostRepo posts = repo(PostRepo.class);
        Post guest = post(okafor, PostCategory.announcement, "Guest lecture: algorithms in industry",
                "An engineer from a logistics company will talk about route optimisation in practice. Thursday 16:00, Main Auditorium. All years welcome.", false);
        Post study = post(students.get(4), PostCategory.discussion, "Best quiet place to study after 6 pm?",
                "The reading room fills up fast during exams. Where do you all go?", false);
        Post notes = post(students.get(7), PostCategory.question, "Anyone have clean notes for MA301 week 6?",
                "I missed the lecture on joint distributions.", true);
        Post poll = post(alex, PostCategory.poll, "Coding club meetup — which day works?", "We'll book a lab for two hours.", false);
        poll.pollOptions = new ArrayList<>(List.of("Tuesday evening", "Thursday evening", "Saturday morning"));
        posts.saveAll(List.of(guest, study, notes, poll));
        guest.likedBy.addAll(List.of(alex.id, priya.id, mateo.id));
        posts.save(guest);

        CommentRepo comments = repo(CommentRepo.class);
        comments.save(comment(study, priya, "Library 2nd floor (silent study) is open late during exams."));
        comments.save(comment(study, mateo, "The quiet lounge upstairs in the Student Centre is usually empty."));
        comments.save(comment(notes, students.get(9), "I'll upload mine to the class group tonight."));
        PollVoteRepo votes = repo(PollVoteRepo.class);
        for (int k = 1; k < 14; k++) {
            PollVote v = new PollVote();
            v.institutionId = inst; v.postId = poll.id; v.voterId = students.get(k).id; v.optionIndex = k % 3 == 0 ? 2 : k % 2;
            votes.save(v);
        }

        LostFoundRepo lf = repo(LostFoundRepo.class);
        LostFoundItem bottle = new LostFoundItem();
        bottle.institutionId = inst; bottle.type = LostFoundType.lost; bottle.reporterId = priya.id; bottle.title = "Blue steel water bottle";
        bottle.description = "Has a mountain sticker on it. Probably left near the windows."; bottle.category = "Personal items";
        bottle.poiId = "lib-reading"; bottle.nodeId = poi("lib-reading").nodeId; bottle.occurredAt = Instant.now().minus(Duration.ofHours(20));
        LostFoundItem card = new LostFoundItem();
        card.institutionId = inst; card.type = LostFoundType.found; card.reporterId = mateo.id; card.title = "Student ID card";
        card.description = "Found on a table in the food court around lunchtime. Handed nothing to security yet — message me.";
        card.category = "ID card"; card.poiId = "sc-food"; card.nodeId = poi("sc-food").nodeId; card.occurredAt = Instant.now().minus(Duration.ofHours(5));
        card.verificationQuestion = "What colour is the lanyard attached to it?";
        lf.saveAll(List.of(bottle, card));

        ClubRepo clubs = repo(ClubRepo.class);
        GroupRepo groups = repo(GroupRepo.class);
        GroupMemberRepo gm = repo(GroupMemberRepo.class);
        ClubMemberRepo cm = repo(ClubMemberRepo.class);
        Club coding = club("Coding Club", "Technology", "Weekly problem-solving sessions, hack nights and open-source sprints.",
                "Tuesdays 18:00, Computer Lab 2", alex, true, "New members welcome — no experience needed.");
        Club robotics = club("Robotics Society", "Technology", "We build and race small autonomous robots.", "Fridays 16:00, Electronics Workshop",
                students.get(10), false, null);
        Club photo = club("Photography Club", "Arts", "Photo walks around campus and an end-of-term exhibition.", "Alternate Saturdays",
                students.get(13), true, "Looking for people to help with the exhibition.");
        Club debate = club("Debate Union", "Speaking", "Parliamentary-style debates and inter-college competitions.", "Wednesdays 17:00, Seminar Room",
                students.get(5), false, null);
        Club football = club("Football Club", "Sports", "Casual and competitive five-a-side.", "Mon & Thu 17:30, Sports Field", students.get(16), true, null);
        for (Club c : List.of(coding, robotics, photo, debate, football)) {
            clubs.save(c);
            ChatGroup g = group(GroupKind.club, c.name, "Members-only chat for " + c.name + ".", null, c.leadId);
            groups.save(g);
            c.groupId = g.id;
            clubs.save(c);
            List<UserAccount> members = new ArrayList<>();
            members.add(students.stream().filter(s -> s.id.equals(c.leadId)).findFirst().orElseThrow());
            for (UserAccount s : students) if (!s.id.equals(c.leadId) && rnd.nextDouble() < 0.3) members.add(s);
            for (UserAccount s : members) {
                ClubMember m = new ClubMember();
                m.institutionId = inst; m.clubId = c.id; m.userId = s.id;
                cm.save(m);
                gm.save(member(g, s, s.id.equals(c.leadId)));
            }
        }

        EventRepo events = repo(EventRepo.class);
        CampusEvent hack = event("Hack the Quad — 24-hour hackathon", "Teams of 2–4 build something useful for campus life. Food provided.",
                EventCategory.hackathon, at(today.plusDays(10), "10:00", zone), at(today.plusDays(11), "10:00", zone), "aud-main", "Coding Club", coding.id,
                "https://example.org/hackathon", okafor);
        CampusEvent git = event("Intro to Git & GitHub", "Hands-on workshop. Bring a laptop.", EventCategory.workshop,
                at(today.plusDays(4), "17:00", zone), at(today.plusDays(4), "18:30", zone), "sci-302", "Coding Club", coding.id, null, alex);
        CampusEvent guestTalk = event("Guest lecture: algorithms in industry", "Route optimisation at a logistics company.", EventCategory.lecture,
                at(next(today, 4), "16:00", zone), at(next(today, 4), "17:00", zone), "aud-main", "Dept. of Computer Science", null, null, okafor);
        CampusEvent cultural = event("Cultural evening", "Music, food stalls and performances from student societies.", EventCategory.cultural,
                at(today.plusDays(17), "18:00", zone), at(today.plusDays(17), "21:30", zone), "sc-food", "Student Affairs", null, null, admin);
        CampusEvent match = event("Five-a-side friendly", "Students vs staff. Spectators welcome.", EventCategory.sports,
                at(today.plusDays(6), "17:30", zone), at(today.plusDays(6), "19:00", zone), "out-field", "Football Club", football.id, null, admin);
        events.saveAll(List.of(hack, git, guestTalk, cultural, match));
        RsvpRepo rsvps = repo(RsvpRepo.class);
        for (UserAccount s : students.subList(0, 9)) {
            EventRsvp r = new EventRsvp();
            r.institutionId = inst; r.eventId = hack.id; r.userId = s.id;
            rsvps.save(r);
        }

        // Course group and a project group with a few messages.
        ChatGroup cs301Group = group(GroupKind.course, cs301.code + " · " + cs301.name, "Class group for " + cs301.name + ". Your teacher moderates it.",
                cs301.id, okafor.id);
        groups.save(cs301Group);
        gm.save(member(cs301Group, okafor, true));
        for (UserAccount s : students) gm.save(member(cs301Group, s, false));
        GroupMessageRepo msgs = repo(GroupMessageRepo.class);
        msgs.save(message(cs301Group, okafor, "Welcome! Use this group for questions about problem sets. Please keep it on topic.", null));
        msgs.save(message(cs301Group, students.get(3), "Is question 5 on PS4 asking for the proof or just the algorithm?", null));
        msgs.save(message(cs301Group, okafor, "Both — a short exchange argument is enough.", null));
        msgs.save(message(cs301Group, okafor, "Would a review session before the end-term help?", List.of("Yes, please", "Not needed")));

        ChatGroup team = group(GroupKind.project, "DB project — Team 4", "Milestone planning for CS305.", cs305.id, alex.id);
        groups.save(team);
        gm.save(member(team, alex, true));
        gm.save(member(team, priya, false));
        gm.save(member(team, mateo, false));
        msgs.save(message(team, alex, "I'll draft the schema tonight, can someone take the queries?", null));
        msgs.save(message(team, priya, "I'll do queries 1–5.", null));

        // Transport.
        TransportRoute loop = new TransportRoute();
        loop.institutionId = inst; loop.name = "Campus Loop"; loop.color = "#1F4E5F";
        loop.description = "Free shuttle around the campus ring road.";
        loop.stops = new ArrayList<>(List.of("Main Gate|0", "Library|4", "Student Centre|7", "Engineering Hall|10", "Main Gate|15"));
        List<String> deps = new ArrayList<>();
        for (int m = 7 * 60 + 30; m <= 19 * 60 + 30; m += 20) deps.add(String.format("%02d:%02d", m / 60, m % 60));
        loop.departures = deps; loop.days = "1,2,3,4,5,6"; loop.campusStopPoiId = "out-bus";
        TransportRoute city = new TransportRoute();
        city.institutionId = inst; city.name = "City Link"; city.color = "#E8A33D";
        city.description = "Express bus between the city centre and the Main Gate.";
        city.stops = new ArrayList<>(List.of("Central Station|0", "Riverside|12", "Main Gate|25"));
        city.departures = new ArrayList<>(List.of("07:00", "08:00", "09:30", "12:00", "15:00", "17:30", "19:00"));
        city.days = "1,2,3,4,5"; city.campusStopPoiId = "out-bus";
        repo(TransportRouteRepo.class).saveAll(List.of(loop, city));
        TransportNotice tn = new TransportNotice();
        tn.institutionId = inst; tn.routeId = city.id; tn.message = "City Link may run about 10 minutes late this week because of roadworks on Riverside.";
        tn.expiresAt = Instant.now().plus(Duration.ofDays(5));
        repo(TransportNoticeRepo.class).save(tn);

        // Emergency.
        EmergencyContactRepo ec = repo(EmergencyContactRepo.class);
        ec.saveAll(List.of(
                contact("Emergency services", "112", "Works from most mobile phones worldwide. Use your local number (911, 999, 000…) if you know it.", 0, null),
                contact("Campus security (24/7)", "+15550100", "Demo number — replace it in Admin → Emergency.", 1, "out-gate"),
                contact("Health room", "+15550101", "First aid, Science Block ground floor. Weekdays 08:00–18:00.", 2, "sci-health"),
                contact("Counselling & wellbeing", "+15550102", "Confidential support. Student Centre, 1st floor.", 3, "sc-counsel")));
        SafetyAlert drill = new SafetyAlert();
        drill.institutionId = inst; drill.title = "Fire drill in the Science Block";
        drill.body = "Planned drill on " + next(today, 4).getDayOfWeek().getDisplayName(java.time.format.TextStyle.FULL, Locale.ENGLISH)
                + " at 11:00. Leave by the nearest exit and gather on the Quad.";
        drill.severity = "info"; drill.expiresAt = Instant.now().plus(Duration.ofDays(3)); drill.createdBy = admin.id;
        repo(SafetyAlertRepo.class).save(drill);
    }

    private Post post(UserAccount author, PostCategory cat, String title, String body, boolean anonymous) {
        Post p = new Post();
        p.institutionId = inst; p.authorId = author.id; p.category = cat; p.title = title; p.body = body; p.anonymous = anonymous;
        return p;
    }

    private PostComment comment(Post p, UserAccount author, String body) {
        PostComment c = new PostComment();
        c.institutionId = inst; c.postId = p.id; c.authorId = author.id; c.body = body;
        return c;
    }

    private Club club(String name, String category, String description, String meeting, UserAccount lead, boolean recruiting, String note) {
        Club c = new Club();
        c.institutionId = inst; c.name = name; c.category = category; c.description = description; c.meetingInfo = meeting;
        c.leadId = lead.id; c.recruiting = recruiting; c.recruitingNote = note;
        return c;
    }

    private ChatGroup group(GroupKind kind, String name, String description, String courseId, String ownerId) {
        ChatGroup g = new ChatGroup();
        g.institutionId = inst; g.kind = kind; g.name = name; g.description = description; g.courseId = courseId; g.ownerId = ownerId;
        return g;
    }

    private GroupMember member(ChatGroup g, UserAccount u, boolean moderator) {
        GroupMember m = new GroupMember();
        m.institutionId = inst; m.groupId = g.id; m.userId = u.id; m.moderator = moderator;
        return m;
    }

    private GroupMessage message(ChatGroup g, UserAccount author, String body, List<String> poll) {
        GroupMessage m = new GroupMessage();
        m.institutionId = inst; m.groupId = g.id; m.authorId = author.id; m.body = body;
        if (poll != null) m.pollOptions = new ArrayList<>(poll);
        return m;
    }

    private CampusEvent event(String title, String description, EventCategory cat, Instant start, Instant end, String poiId,
                              String organizer, String clubId, String url, UserAccount by) {
        CampusEvent e = new CampusEvent();
        e.institutionId = inst; e.title = title; e.description = description; e.category = cat; e.startsAt = start; e.endsAt = end;
        e.poiId = poiId; e.organizer = organizer; e.clubId = clubId; e.registrationUrl = url; e.createdBy = by.id;
        return e;
    }

    private EmergencyContact contact(String name, String phone, String description, int order, String poiId) {
        EmergencyContact c = new EmergencyContact();
        c.institutionId = inst; c.name = name; c.phone = phone; c.description = description; c.sortOrder = order; c.poiId = poiId;
        return c;
    }

    // =========================================================================================
    // Personal demo data (only Alex and Dr. Okafor)
    // =========================================================================================

    private void seedPersonal(ZoneId zone, LocalDate today, UserAccount alex, UserAccount okafor, Course cs301, Course cs305, Course ma301) {
        TaskRepo tasks = repo(TaskRepo.class);
        tasks.save(task(alex, "Book a group study room for Team 4", at(today.plusDays(1), "12:00", zone), Priority.medium, null));
        tasks.save(task(alex, "Revise dynamic programming", at(today.plusDays(2), "20:00", zone), Priority.high, cs301.id));
        tasks.save(task(alex, "Return library book", at(today.plusDays(6), "17:00", zone), Priority.low, null));
        tasks.save(task(okafor, "Finalise end-term question paper", at(today.plusDays(8), "17:00", zone), Priority.high, cs301.id));

        NoteRepo notes = repo(NoteRepo.class);
        NoteEntry n1 = new NoteEntry();
        n1.institutionId = inst; n1.ownerId = alex.id; n1.courseId = cs301.id; n1.title = "Greedy vs dynamic programming";
        n1.body = "Greedy: make the locally best choice and never revisit it. Works when the problem has the greedy-choice property.\n\n"
                + "DP: break into overlapping subproblems, store answers. Use when choices depend on future decisions.\n\n"
                + "Exchange argument: show any optimal solution can be transformed into the greedy one without getting worse.";
        n1.pinned = true; n1.updatedAt = Instant.now().minus(Duration.ofDays(1));
        NoteEntry n2 = new NoteEntry();
        n2.institutionId = inst; n2.ownerId = alex.id; n2.courseId = ma301.id; n2.title = "Distributions cheat sheet";
        n2.body = "Binomial: n trials, p success. Mean np, variance np(1−p).\nPoisson: rate λ, mean = variance = λ.\nNormal: standardise with z = (x − μ)/σ.";
        n2.updatedAt = Instant.now().minus(Duration.ofDays(3));
        notes.saveAll(List.of(n1, n2));

        HabitRepo habits = repo(HabitRepo.class);
        HabitLogRepo logs = repo(HabitLogRepo.class);
        String[][] hs = {{"Read for 20 minutes", "book", "5"}, {"Drink 2 litres of water", "water", "7"}, {"Review lecture notes", "notes", "4"}};
        for (String[] hd : hs) {
            Habit hb = new Habit();
            hb.institutionId = inst; hb.ownerId = alex.id; hb.name = hd[0]; hb.icon = hd[1]; hb.targetPerWeek = Integer.parseInt(hd[2]);
            habits.save(hb);
            for (int d = 1; d <= 20; d++) {
                if (rnd.nextDouble() < 0.65) {
                    HabitLog l = new HabitLog();
                    l.institutionId = inst; l.habitId = hb.id; l.ownerId = alex.id; l.day = today.minusDays(d);
                    logs.save(l);
                }
            }
        }

        StudySessionRepo sessions = repo(StudySessionRepo.class);
        String[] courseIds = {cs301.id, cs305.id, ma301.id, null};
        for (int d = 0; d < 14; d++) {
            int count = rnd.nextInt(3);
            for (int k = 0; k < count; k++) {
                StudySession s = new StudySession();
                s.institutionId = inst; s.ownerId = alex.id; s.courseId = courseIds[rnd.nextInt(courseIds.length)];
                s.minutes = 25; s.label = "Focus";
                s.startedAt = at(today.minusDays(d + 1), (17 + k) + ":00", zone);
                sessions.save(s);
            }
        }

        SavedPlaceRepo places = repo(SavedPlaceRepo.class);
        places.save(place(alex, "favorite", "lib-reading", 6));
        places.save(place(alex, "favorite", "sc-food", 9));
        places.save(place(alex, "recent", "sci-201", 14));
        places.save(place(alex, "recent", "sci-301", 5));
        places.save(place(alex, "recent", "sc-coffee", 3));
    }

    private PersonalTask task(UserAccount owner, String title, Instant due, Priority p, String courseId) {
        PersonalTask t = new PersonalTask();
        t.institutionId = inst; t.ownerId = owner.id; t.title = title; t.dueAt = due; t.priority = p; t.courseId = courseId;
        return t;
    }

    private SavedPlace place(UserAccount owner, String kind, String poiId, int visits) {
        SavedPlace s = new SavedPlace();
        s.institutionId = inst; s.ownerId = owner.id; s.kind = kind; s.poiId = poiId; s.visits = visits;
        s.lastUsedAt = Instant.now().minus(Duration.ofHours(rnd.nextInt(72) + 1));
        return s;
    }

    // =========================================================================================
    // Campus map: four multi-storey buildings, an auditorium and the outdoor paths between them
    // =========================================================================================

    private record Building(String code, String name, double x0, double y0, double x1, double y1, int floors) {
        double midY() { return (y0 + y1) / 2; }
        int corridorCount() { return Math.max(3, (int) Math.round((x1 - x0 - 10) / 10.0) + 1); }
        double corridorX(int k) { return x0 + 5 + k * (x1 - x0 - 10) / (corridorCount() - 1); }
    }

    private void buildCampus() {
        Building sci = new Building("SCI", "Science Block", 5, 5, 45, 27, 4);
        Building lib = new Building("LIB", "Library", 62, 5, 92, 25, 3);
        Building eng = new Building("ENG", "Engineering Hall", 5, 45, 45, 67, 3);
        Building sc = new Building("SC", "Student Centre", 62, 45, 100, 65, 2);
        Building aud = new Building("AUD", "Auditorium", 108, 5, 136, 25, 1);
        for (Building b : List.of(sci, lib, eng, sc, aud)) building(b);

        // Entrances (ground floor).
        entrance(sci, "SCI-0-ENT", "Science Block entrance", 25, sci.y1, 1);
        entrance(lib, "LIB-0-ENT", "Library main entrance", 77, lib.y1, 1);
        entrance(lib, "LIB-0-SIDE", "Library side door", lib.x0, 15, 0);
        entrance(eng, "ENG-0-ENT", "Engineering Hall north entrance", 25, eng.y0, 2);
        entrance(eng, "ENG-0-EAST", "Engineering Hall east entrance", eng.x1, 56, 3);
        entrance(sc, "SC-0-ENT", "Student Centre entrance", 81, sc.y0, 2);
        entrance(sc, "SC-0-WEST", "Student Centre west entrance", sc.x0, 55, 0);
        entrance(aud, "AUD-0-ENT", "Auditorium entrance", 121, aud.y1, 1);

        // Outdoor network.
        node("OUT-QUAD", "The Quad", "Outdoor", 0, 53, 36, NodeKind.place);
        node("OUT-EAST", "East Walk", "Outdoor", 0, 105, 36, NodeKind.place);
        node("OUT-SOUTH", "South Path", "Outdoor", 0, 53, 58, NodeKind.place);
        node("OUT-GATE", "Main Gate", "Outdoor", 0, 145, 36, NodeKind.entrance);
        node("OUT-BUS", "Bus Stop", "Outdoor", 0, 146, 46, NodeKind.place);
        node("OUT-FIELD", "Sports Field", "Outdoor", 0, 125, 55, NodeKind.place);
        node("OUT-PARK", "Car Park", "Outdoor", 0, 120, 76, NodeKind.place);
        node("OUT-STEPS", "Library steps", "Outdoor", 0, 55, 15, NodeKind.stairs);

        link("SCI-0-ENT", "OUT-QUAD", EdgeType.outdoor, true);
        link("LIB-0-ENT", "OUT-QUAD", EdgeType.ramp, true);
        link("LIB-0-SIDE", "OUT-STEPS", EdgeType.stairs, false);      // stepped side path: quicker, not step-free
        link("OUT-STEPS", "SCI-0-ENT", EdgeType.outdoor, false);
        link("ENG-0-ENT", "OUT-QUAD", EdgeType.ramp, true).steep();     // short but steep ramp
        link("ENG-0-EAST", "OUT-SOUTH", EdgeType.outdoor, true);
        link("OUT-SOUTH", "OUT-QUAD", EdgeType.outdoor, true);
        link("OUT-SOUTH", "SC-0-WEST", EdgeType.outdoor, true);
        link("SC-0-ENT", "OUT-QUAD", EdgeType.outdoor, true);
        link("SC-0-ENT", "OUT-EAST", EdgeType.outdoor, true);
        link("OUT-QUAD", "OUT-EAST", EdgeType.outdoor, true);
        link("AUD-0-ENT", "OUT-EAST", EdgeType.outdoor, true);
        link("OUT-EAST", "OUT-GATE", EdgeType.outdoor, true);
        link("OUT-GATE", "OUT-BUS", EdgeType.outdoor, true);
        link("OUT-EAST", "OUT-FIELD", EdgeType.outdoor, true);
        link("OUT-FIELD", "OUT-PARK", EdgeType.outdoor, true);
        link("OUT-FIELD", "OUT-BUS", EdgeType.outdoor, true);
        link("OUT-GATE", "OUT-PARK", EdgeType.outdoor, true);
        // Covered first-floor skybridge Science Block ↔ Library (keeps "indoor only" routes possible).
        link("SCI-1-S", "LIB-1-E", EdgeType.corridor, true);

        // Places. room(building, floor, corridorIndex, side, id, roomNumber, name, category, capacity, keywords…)
        room(sci, 0, 0, 1, "sci-g01", "G01", "Chemistry Lab", PoiCategory.lab, 30, "chemistry", "lab");
        room(sci, 0, 2, 1, "sci-g04", "G04", "Physics Lab", PoiCategory.lab, 30, "physics", "lab");
        room(sci, 0, 3, 1, "sci-health", "G06", "Health Room", PoiCategory.firstAid, 0, "first aid", "nurse", "medical", "clinic", "sick bay");
        room(sci, 0, 1, -1, "sci-wc0", null, "Restrooms (ground floor)", PoiCategory.restroom, 0, "toilet", "washroom", "bathroom", "wc")
                .accessible(false, true);
        room(sci, 0, 3, -1, "sci-water0", null, "Water fountain", PoiCategory.water, 0, "drinking water", "refill");
        room(sci, 1, 0, 1, "sci-101", "101", "Lecture Room 101", PoiCategory.classroom, 60).room(60);
        room(sci, 1, 1, 1, "sci-102", "102", "Lecture Room 102", PoiCategory.classroom, 60).room(60);
        room(sci, 1, 2, -1, "sci-105", "105", "Study Lounge", PoiCategory.studySpace, 24, "study", "lounge");
        room(sci, 1, 3, 1, "sci-print1", null, "Print station", PoiCategory.printing, 0, "print", "printer", "photocopy", "xerox");
        room(sci, 1, 3, -1, "sci-wc1", null, "Restrooms (1st floor)", PoiCategory.restroom, 0, "toilet", "washroom").accessible(false, true);
        room(sci, 2, 0, 1, "sci-201", "201", "Lecture Hall 201", PoiCategory.classroom, 90, "lecture hall").room(90);
        room(sci, 2, 2, 1, "sci-203", "203", "Seminar Room 203", PoiCategory.classroom, 30, "seminar").room(30);
        room(sci, 2, 3, 1, "sci-204", "204", "Tutorial Room 204", PoiCategory.classroom, 30, "tutorial").room(30);
        room(sci, 2, 1, -1, "sci-water2", null, "Water fountain", PoiCategory.water, 0, "drinking water");
        room(sci, 2, 3, -1, "sci-wc2", null, "Restrooms (2nd floor)", PoiCategory.restroom, 0, "toilet", "washroom");
        room(sci, 3, 0, 1, "sci-301", "301", "Computer Lab 1", PoiCategory.lab, 40, "computer lab", "computers", "pc").room(40);
        room(sci, 3, 1, 1, "sci-302", "302", "Computer Lab 2", PoiCategory.lab, 40, "computer lab", "computers", "pc").room(40);
        room(sci, 3, 3, 1, "sci-305", "305", "Faculty Offices", PoiCategory.office, 0, "staff room", "professors", "office hours");
        room(sci, 3, 2, -1, "sci-quiet", "306", "Quiet Study Room", PoiCategory.studySpace, 16, "silent", "study");

        room(lib, 0, 1, 1, "lib-desk", null, "Library Help Desk", PoiCategory.library, 0, "library", "books", "borrow").hours("08:00–23:00");
        room(lib, 0, 0, -1, "lib-print", null, "Print & Copy Centre", PoiCategory.printing, 0, "print", "copy", "xerox", "binding").hours("09:00–18:00");
        room(lib, 0, 2, -1, "lib-wc", null, "Restrooms (accessible)", PoiCategory.restroom, 0, "toilet", "washroom").accessible(true, true);
        room(lib, 0, 2, 1, "lib-water", null, "Water refill station", PoiCategory.water, 0, "drinking water", "bottle");
        room(lib, 1, 0, 1, "lib-reading", null, "Reading Room", PoiCategory.studySpace, 80, "reading", "study").hours("08:00–23:00");
        room(lib, 1, 2, 1, "lib-group", "L104", "Group Study Rooms", PoiCategory.studySpace, 24, "group study", "discussion room").room(24);
        room(lib, 1, 1, -1, "lib-stacks", null, "Book Stacks", PoiCategory.library, 0, "books", "shelves");
        room(lib, 2, 1, 1, "lib-silent", null, "Silent Study Floor", PoiCategory.studySpace, 60, "silent", "quiet");
        room(lib, 2, 2, 1, "lib-media", "L203", "Digital Media Lab", PoiCategory.lab, 25, "media", "mac", "editing").room(25);

        room(eng, 0, 1, 1, "eng-g02", "G02", "Electronics Workshop", PoiCategory.lab, 30, "electronics", "workshop");
        room(eng, 0, 0, -1, "eng-water", null, "Water fountain", PoiCategory.water, 0, "drinking water");
        room(eng, 0, 3, -1, "eng-wc", null, "Restrooms", PoiCategory.restroom, 0, "toilet", "washroom").accessible(false, true);
        room(eng, 1, 0, 1, "eng-e101", "E101", "Classroom E101", PoiCategory.classroom, 60).room(60);
        room(eng, 1, 1, 1, "eng-e102", "E102", "Classroom E102", PoiCategory.classroom, 60).room(60);
        room(eng, 1, 3, 1, "eng-e104", "E104", "Design Studio", PoiCategory.lab, 30, "studio", "design");
        room(eng, 2, 0, 1, "eng-e201", "E201", "Systems Lab", PoiCategory.lab, 40, "computer lab", "systems").room(40);
        room(eng, 2, 2, 1, "eng-e202", "E202", "Networks Lab", PoiCategory.lab, 40, "networks", "computer lab").room(40);
        room(eng, 2, 3, -1, "eng-offices", "E205", "Faculty Offices", PoiCategory.office, 0, "staff room", "professors");

        room(sc, 0, 0, 1, "sc-food", null, "Food Court", PoiCategory.food, 200, "canteen", "cafeteria", "lunch", "eat", "mess").hours("07:30–21:00");
        room(sc, 0, 2, 1, "sc-coffee", null, "Coffee Bar", PoiCategory.food, 40, "coffee", "cafe", "snacks", "tea").hours("08:00–19:00");
        room(sc, 0, 3, -1, "sc-atm", null, "ATM", PoiCategory.atm, 0, "cash", "bank", "money");
        room(sc, 0, 1, -1, "sc-store", null, "Campus Store", PoiCategory.shop, 0, "stationery", "books", "merch", "shop").hours("09:00–18:00");
        room(sc, 0, 3, 1, "sc-wc", null, "Restrooms (accessible)", PoiCategory.restroom, 0, "toilet", "washroom").accessible(true, true);
        room(sc, 1, 0, 1, "sc-affairs", "S101", "Student Affairs Office", PoiCategory.office, 0, "admin", "office", "documents", "id card");
        room(sc, 1, 1, 1, "sc-counsel", "S102", "Counselling & Wellbeing", PoiCategory.firstAid, 0, "counselling", "wellbeing", "mental health");
        room(sc, 1, 2, 1, "sc-clubs", "S104", "Club Rooms", PoiCategory.amenity, 0, "clubs", "societies");
        room(sc, 1, 3, -1, "sc-lounge", "S106", "Quiet Lounge", PoiCategory.studySpace, 20, "lounge", "study");
        room(sc, 1, 3, 1, "sc-water", null, "Water fountain", PoiCategory.water, 0, "drinking water");

        room(aud, 0, 1, 1, "aud-main", null, "Main Auditorium", PoiCategory.auditorium, 400, "auditorium", "hall", "exam hall");
        room(aud, 0, 0, -1, "aud-wc", null, "Restrooms", PoiCategory.restroom, 0, "toilet", "washroom").accessible(true, true);

        poiAt("out-gate", "Main Gate", PoiCategory.amenity, "OUT-GATE", "entrance", "security", "gate");
        poiAt("out-bus", "Bus Stop", PoiCategory.busStop, "OUT-BUS", "bus", "shuttle", "transport");
        poiAt("out-field", "Sports Field", PoiCategory.sports, "OUT-FIELD", "football", "sports", "ground", "gym");
        poiAt("out-park", "Car Park", PoiCategory.parking, "OUT-PARK", "parking", "car", "bike");
        poiAt("out-quad", "The Quad", PoiCategory.amenity, "OUT-QUAD", "lawn", "assembly point");

        // Accessibility facts at building level.
        buildingPoi(sci, "SCI-0-ENT", true);
        buildingPoi(lib, "LIB-0-ENT", true);
        buildingPoi(eng, "ENG-0-EAST", true);
        buildingPoi(sc, "SC-0-ENT", true);
        buildingPoi(aud, "AUD-0-ENT", true);

        // Digital twin maintenance flag example.
        nodeMap.get("ENG-2-E").maintenanceNote = "Top-floor elevator door is slow — allow an extra minute.";

        repo(NodeRepo.class).saveAll(nodeMap.values());
        repo(EdgeRepo.class).saveAll(edgeList);
        repo(PoiRepo.class).saveAll(poiList);

        // QR checkpoints at every entrance and every elevator lobby.
        CheckpointRepo cps = repo(CheckpointRepo.class);
        for (NodeEntity n : nodeMap.values()) {
            if (n.kind == NodeKind.entrance || n.kind == NodeKind.elevator) {
                Checkpoint c = new Checkpoint();
                c.institutionId = inst; c.nodeId = n.id;
                c.code = "NF-" + n.id;
                c.label = n.kind == NodeKind.elevator ? n.building + " · floor " + n.floor + " lift lobby" : n.label;
                cps.save(c);
            }
        }
    }

    private void building(Building b) {
        for (int f = 0; f < b.floors; f++) {
            String prev = null;
            for (int k = 0; k < b.corridorCount(); k++) {
                String id = b.code + "-" + f + "-C" + k;
                node(id, b.name + " corridor", b.name, f, b.corridorX(k), b.midY(), NodeKind.place);
                if (prev != null) link(prev, id, EdgeType.corridor, true);
                prev = id;
            }
            if (b.floors > 1) {
                node(b.code + "-" + f + "-E", b.name + " elevator", b.name, f, b.x0 + 2, b.midY(), NodeKind.elevator);
                node(b.code + "-" + f + "-S", b.name + " stairs", b.name, f, b.x1 - 2, b.midY(), NodeKind.stairs);
                link(b.code + "-" + f + "-E", b.code + "-" + f + "-C0", EdgeType.corridor, true);
                link(b.code + "-" + f + "-S", b.code + "-" + f + "-C" + (b.corridorCount() - 1), EdgeType.corridor, true);
                if (f > 0) {
                    edgeList.add(new EdgeEntity(inst, b.code + "-" + (f - 1) + "-E", b.code + "-" + f + "-E", 5, EdgeType.elevator, true));
                    edgeList.add(new EdgeEntity(inst, b.code + "-" + (f - 1) + "-S", b.code + "-" + f + "-S", 9, EdgeType.stairs, false));
                }
            }
        }
    }

    private void entrance(Building b, String id, String label, double x, double y, int corridorIndex) {
        node(id, label, b.name, 0, x, y, NodeKind.entrance);
        link(id, b.code + "-0-C" + corridorIndex, EdgeType.corridor, true);
    }

    private NodeEntity node(String id, String label, String building, int floor, double x, double y, NodeKind kind) {
        NodeEntity n = new NodeEntity(inst, id, label, building, floor, AcademicService.round1(x), AcademicService.round1(y), kind);
        nodeMap.put(id, n);
        return n;
    }

    private EdgeEntity link(String a, String b, EdgeType type, boolean accessible) {
        NodeEntity na = nodeMap.get(a), nb = nodeMap.get(b);
        if (na == null || nb == null) throw new IllegalStateException("Unknown node in seed: " + (na == null ? a : b));
        double d = Math.max(2, Math.hypot(na.x - nb.x, na.y - nb.y));
        EdgeEntity e = new EdgeEntity(inst, a, b, AcademicService.round1(type == EdgeType.outdoor ? d * 1.1 : d), type, accessible);
        edgeList.add(e);
        return e;
    }

    private PoiEntity room(Building b, int floor, int k, int side, String id, String roomNo, String name, PoiCategory cat, int capacity,
                           String... keywords) {
        String nodeId = b.code + "-" + floor + "-" + (roomNo != null ? roomNo : id.toUpperCase(Locale.ROOT));
        node(nodeId, name, b.name, floor, b.corridorX(k) + (side < 0 ? 2 : 0), b.midY() - side * 6.5, NodeKind.place);
        link(nodeId, b.code + "-" + floor + "-C" + k, EdgeType.corridor, true);
        List<String> kw = new ArrayList<>(Arrays.asList(keywords));
        if (roomNo != null) kw.add(b.code.toLowerCase(Locale.ROOT) + " " + roomNo.toLowerCase(Locale.ROOT));
        PoiEntity p = new PoiEntity(inst, id, name, cat, b.name, b.code, floor, roomNo, nodeId, kw);
        if (capacity > 0) p.capacity = capacity;
        poiList.add(p);
        return p;
    }

    private void poiAt(String id, String name, PoiCategory cat, String nodeId, String... keywords) {
        poiList.add(new PoiEntity(inst, id, name, cat, "Outdoor", null, 0, null, nodeId, Arrays.asList(keywords)));
    }

    private void buildingPoi(Building b, String entranceNode, boolean accessibleEntrance) {
        PoiEntity p = new PoiEntity(inst, b.code.toLowerCase(Locale.ROOT) + "-block", b.name, PoiCategory.block, b.name, b.code, 0, null,
                entranceNode, List.of(b.code.toLowerCase(Locale.ROOT), "building", "block"));
        p.accessibleEntrance = accessibleEntrance;
        p.description = b.floors == 1 ? "Single storey." : b.floors + " floors, lift and stairs at either end of the main corridor.";
        poiList.add(p);
    }

    private PoiEntity poi(String id) {
        return poiList.stream().filter(p -> p.id.equals(id)).findFirst().orElseThrow();
    }

    // =========================================================================================
    // Helpers
    // =========================================================================================

    private static double clamp(double v, double lo, double hi) { return Math.max(lo, Math.min(hi, v)); }

    /** Next date (after today) falling on the given ISO weekday. */
    private static LocalDate next(LocalDate today, int weekday) {
        LocalDate d = today.plusDays(1);
        while (d.getDayOfWeek().getValue() != weekday) d = d.plusDays(1);
        return d;
    }

    /** Most recent date (before today) falling on the given ISO weekday. */
    private static LocalDate previous(LocalDate today, int weekday) {
        LocalDate d = today.minusDays(1);
        while (d.getDayOfWeek().getValue() != weekday) d = d.minusDays(1);
        return d;
    }

    private static Instant at(LocalDate d, String hm, ZoneId zone) {
        String[] p = hm.split(":");
        return d.atTime(Integer.parseInt(p[0]), Integer.parseInt(p[1])).atZone(zone).toInstant();
    }
}
