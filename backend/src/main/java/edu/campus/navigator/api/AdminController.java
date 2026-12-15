package edu.campus.navigator.api;

import edu.campus.navigator.domain.*;
import edu.campus.navigator.domain.Academic.*;
import edu.campus.navigator.domain.CampusInfo.*;
import edu.campus.navigator.domain.Community.ChatGroup;
import edu.campus.navigator.domain.Community.GroupMember;
import edu.campus.navigator.domain.Enums.*;
import edu.campus.navigator.realtime.RealtimeHub;
import edu.campus.navigator.repo.Repositories.*;
import edu.campus.navigator.security.AuthUser;
import edu.campus.navigator.service.AcademicService;
import edu.campus.navigator.service.GradeScale;
import edu.campus.navigator.service.InboxService;
import edu.campus.navigator.service.Tx;
import edu.campus.navigator.util.Http;
import edu.campus.navigator.util.Obj;
import java.time.Instant;
import java.time.LocalDate;
import java.time.temporal.ChronoUnit;
import java.util.*;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

/**
 * Institution administration: settings and join codes, the campus "digital twin" (nodes, paths, places,
 * maintenance), QR checkpoints, courses and enrolment, transport, emergency contacts and safety alerts.
 * The interceptor restricts /admin/** to admins; every query is additionally scoped to the admin's institution.
 */
@RestController
@RequestMapping("/api/v1/admin")
public class AdminController {
    private final AcademicService academics; private final InboxService inbox; private final RealtimeHub hub;
    private final InstitutionRepo institutions; private final UserRepo users; private final NodeRepo nodes; private final EdgeRepo edges;
    private final PoiRepo pois; private final CheckpointRepo checkpoints; private final CourseRepo courses;
    private final EnrollmentRepo enrollments; private final SlotRepo slots; private final TransportRouteRepo routes;
    private final TransportNoticeRepo notices; private final EmergencyContactRepo contacts; private final SafetyAlertRepo alerts;
    private final AnnouncementRepo announcements;
    @org.springframework.beans.factory.annotation.Autowired private edu.campus.navigator.service.OsmImporter osm;
    @org.springframework.beans.factory.annotation.Autowired private ScheduleChangeRepo changes;
    @org.springframework.beans.factory.annotation.Autowired private AttendanceRepo attendance;
    @org.springframework.beans.factory.annotation.Autowired private AssessmentRepo assessments;
    @org.springframework.beans.factory.annotation.Autowired private MarkRepo marks;
    @org.springframework.beans.factory.annotation.Autowired private CourseWorkRepo work;
    @org.springframework.beans.factory.annotation.Autowired private WorkStateRepo workStates;
    @org.springframework.beans.factory.annotation.Autowired private GroupRepo groups;
    @org.springframework.beans.factory.annotation.Autowired private GroupMemberRepo groupMembers;
    @org.springframework.beans.factory.annotation.Autowired private GroupMessageRepo groupMessages;

    public AdminController(AcademicService academics, InboxService inbox, RealtimeHub hub, InstitutionRepo institutions, UserRepo users,
                           NodeRepo nodes, EdgeRepo edges, PoiRepo pois, CheckpointRepo checkpoints, CourseRepo courses,
                           EnrollmentRepo enrollments, SlotRepo slots, TransportRouteRepo routes, TransportNoticeRepo notices,
                           EmergencyContactRepo contacts, SafetyAlertRepo alerts, AnnouncementRepo announcements) {
        this.academics = academics; this.inbox = inbox; this.hub = hub; this.institutions = institutions; this.users = users;
        this.nodes = nodes; this.edges = edges; this.pois = pois; this.checkpoints = checkpoints; this.courses = courses;
        this.enrollments = enrollments; this.slots = slots; this.routes = routes; this.notices = notices; this.contacts = contacts;
        this.alerts = alerts; this.announcements = announcements;
    }

    // ---- Institution -------------------------------------------------------------------------

    @GetMapping("/institution")
    public Obj institution(AuthUser user) {
        Institution i = academics.institution(user.institutionId());
        return InstitutionController.adminDto(i)
                .with("students", users.findByInstitutionIdAndRole(i.id, Role.student).size())
                .with("teachers", users.findByInstitutionIdAndRole(i.id, Role.teacher).size());
    }

    public record SettingsBody(String name, String shortName, String city, String country, String timezone, Double attendanceTarget,
                               String gradeScale, Double maxGradePoints, Double degreeCredits, String currentTermName,
                               String termStart, String termEnd, Boolean openStudentSignup,
                               String region, String emailDomains, String loginWith,
                               String kind, String website, String address, String avatarStyle) {}

    @PutMapping("/institution")
    @Transactional
    public Obj updateInstitution(AuthUser user, @RequestBody SettingsBody b) {
        Institution i = academics.institution(user.institutionId());
        if (b.name() != null) i.name = Http.required(Http.clip(b.name(), 120), "name");
        if (b.shortName() != null) i.shortName = Http.clip(b.shortName(), 30);
        if (b.city() != null) i.city = Http.clip(b.city(), 80);
        if (b.country() != null) i.country = Http.clip(b.country(), 80);
        if (b.timezone() != null) i.timezone = InstitutionController.validZone(b.timezone());
        if (b.attendanceTarget() != null) {
            if (b.attendanceTarget() < 0 || b.attendanceTarget() > 100) throw Http.bad("Attendance target must be 0–100");
            i.attendanceTarget = b.attendanceTarget();
        }
        if (b.maxGradePoints() != null) i.maxGradePoints = b.maxGradePoints();
        if (b.gradeScale() != null) {
            GradeScale.parse(b.gradeScale(), i.maxGradePoints); // validates; throws on a malformed scale
            i.gradeScale = b.gradeScale().strip();
        }
        if (b.degreeCredits() != null) i.degreeCredits = b.degreeCredits();
        if (b.currentTermName() != null) i.currentTermName = Http.required(Http.clip(b.currentTermName(), 40), "currentTermName");
        if (b.termStart() != null) i.termStart = LocalDate.parse(b.termStart());
        if (b.termEnd() != null) i.termEnd = LocalDate.parse(b.termEnd());
        if (i.termStart != null && i.termEnd != null && !i.termEnd.isAfter(i.termStart)) throw Http.bad("The term must end after it starts.");
        if (b.openStudentSignup() != null) i.openStudentSignup = b.openStudentSignup();
        if (b.region() != null) i.region = Http.clip(b.region(), 80);
        if (b.emailDomains() != null) i.emailDomains = InstitutionController.cleanDomains(b.emailDomains());
        if (b.loginWith() != null) {
            if (!List.of("email", "memberId").contains(b.loginWith())) throw Http.bad("loginWith is email or memberId");
            i.loginWith = b.loginWith();
        }
        if (b.kind() != null) i.kind = Http.clip(b.kind().trim(), 40);
        if (b.address() != null) i.address = Http.clip(b.address().trim(), 300);
        if (b.website() != null) {
            String w = b.website().trim();
            if (!w.isEmpty() && !w.matches("(?i)^https?://.*")) w = "https://" + w;
            if (!w.isEmpty() && !w.matches("(?i)^https?://[a-z0-9-]+(\\.[a-z0-9-]+)+(:[0-9]+)?(/\\S*)?$")) throw Http.bad("That website address doesn't look right.");
            i.website = w.isEmpty() ? null : Http.clip(w, 300);
        }
        if (b.avatarStyle() != null) {
            if (!List.of("generated", "initials").contains(b.avatarStyle())) throw Http.bad("Profile picture style is generated or initials.");
            i.avatarStyle = b.avatarStyle();
        }
        institutions.save(i);
        return InstitutionController.adminDto(i);
    }

    @PostMapping("/institution/rotate-codes")
    @Transactional
    public Obj rotateCodes(AuthUser user) {
        Institution i = academics.institution(user.institutionId());
        i.studentJoinCode = InstitutionController.joinCode("S");
        i.teacherJoinCode = InstitutionController.joinCode("T");
        institutions.save(i);
        return InstitutionController.adminDto(i);
    }

    public record NewPerson(String name, String email, Role role, String memberNumber, String department, Integer year, Integer semester) {}
    public record NewPeople(List<NewPerson> people) {}

    /**
     * Creates student / teacher accounts on the institution's behalf, each with a one-time temporary password
     * the person must change at first sign-in. Rows that fail are reported and skipped; the rest are created.
     */
    @PostMapping("/users")
    @Transactional
    public List<Obj> createUsers(AuthUser user, @RequestBody NewPeople body) {
        Institution inst = academics.institution(user.institutionId());
        List<NewPerson> people = body.people() == null ? List.of() : body.people();
        if (people.size() > 500) throw Http.bad("Add at most 500 people at a time");
        List<Obj> out = new ArrayList<>();
        Set<String> seenEmails = new HashSet<>(), seenIds = new HashSet<>();
        for (NewPerson p : people) {
            Obj row = Obj.of().with("name", p.name()).with("email", p.email()).with("memberNumber", p.memberNumber());
            try {
                Role role = p.role() == null ? Role.student : p.role();
                if (role != Role.student && role != Role.teacher) throw Http.bad("Role must be student or teacher");
                String email = AuthController.normaliseEmail(p.email());
                AuthController.requireInstitutionEmail(inst, email);
                String id = p.memberNumber() == null || p.memberNumber().isBlank() ? null : p.memberNumber().trim();
                if ("memberId".equals(inst.loginWith) && id == null) throw Http.bad("An ID is needed: people sign in with their ID");
                if (!seenEmails.add(email) || users.findByInstitutionIdAndEmailIgnoreCase(inst.id, email).isPresent()) {
                    throw Http.conflict("Someone here already uses this email");
                }
                if (id != null && (!seenIds.add(id.toLowerCase(Locale.ROOT)) || users.findByInstitutionIdAndMemberNumberIgnoreCase(inst.id, id).isPresent())) {
                    throw Http.conflict("Someone here already has this ID");
                }
                String temp = temporaryPassword();
                UserAccount u = new UserAccount();
                u.institutionId = inst.id;
                u.role = role;
                u.name = Http.required(Http.clip(p.name(), 80), "name");
                u.email = email;
                u.memberNumber = id == null ? null : Http.clip(id, 40);
                u.department = Http.clip(p.department(), 80);
                u.year = role == Role.student ? p.year() : null;
                u.semester = role == Role.student ? p.semester() : null;
                u.passwordHash = AuthController.ENCODER.encode(temp);
                u.mustChangePassword = true;
                u.avatarColor = "#3D5A80";
                u.calendarToken = AuthController.randomToken();
                users.save(u);
                out.add(row.with("ok", true).with("id", u.id).with("role", role.name()).with("temporaryPassword", temp));
            } catch (org.springframework.web.server.ResponseStatusException e) {
                out.add(row.with("ok", false).with("error", e.getReason()));
            }
        }
        return out;
    }

    /** Ten characters without look-alikes (no 0/O, 1/l/I), easy to read out or print. */
    static String temporaryPassword() {
        String alphabet = "abcdefghjkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789";
        java.security.SecureRandom r = new java.security.SecureRandom();
        StringBuilder b = new StringBuilder();
        for (int i = 0; i < 10; i++) b.append(alphabet.charAt(r.nextInt(alphabet.length())));
        return b.toString();
    }

    @GetMapping("/users")
    public List<Obj> listUsers(AuthUser user, @RequestParam(required = false) Role role) {
        return users.findAll().stream().filter(u -> u.institutionId.equals(user.institutionId()))
                .filter(u -> role == null || u.role == role)
                .sorted(Comparator.comparing((UserAccount u) -> u.role).thenComparing(u -> u.name))
                .map(u -> Obj.of().with("id", u.id).with("name", u.name).with("email", u.email).with("role", u.role.name())
                        .with("department", u.department).with("year", u.year).with("memberNumber", u.memberNumber))
                .toList();
    }

    // ---- Digital twin: nodes, edges, places ---------------------------------------------------

    public record OsmImportBody(Double latitude, Double longitude, Integer radius) {}

    /**
     * Imports the campus's real paths, buildings and places from OpenStreetMap into our database (replacing an
     * earlier import; hand-made nodes and places stay). Optionally moves the campus location first.
     */
    @PostMapping("/map/import-osm")
    public Obj importOsm(AuthUser user, @RequestBody(required = false) OsmImportBody b) {
        Institution inst = academics.institution(user.institutionId());
        if (b != null && b.latitude() != null && b.longitude() != null) {
            if (Math.abs(b.latitude()) > 90 || Math.abs(b.longitude()) > 180) throw Http.bad("That isn't a valid location.");
            inst.latitude = b.latitude();
            inst.longitude = b.longitude();
            institutions.save(inst);
        }
        int radius = b == null || b.radius() == null ? 700 : Math.max(150, Math.min(2500, b.radius()));
        var r = osm.importCampus(inst, radius);
        hub.toInstitution(inst.id, "MAP_CHANGED", "source", "osm");
        return Obj.of().with("nodes", r.nodes()).with("edges", r.edges()).with("places", r.places()).with("radius", r.radius())
                .with("buildings", r.buildings()).with("entrances", r.entrances()).with("rooms", r.rooms())
                .with("latitude", inst.latitude).with("longitude", inst.longitude);
    }

    @PostMapping("/nodes")
    @Transactional
    public NodeEntity saveNode(AuthUser user, @RequestBody NodeEntity n) {
        Http.required(n.id, "id");
        nodes.findById(n.id).ifPresent(existing -> Http.requireSame(user.institutionId(), existing.institutionId, "Node"));
        n.institutionId = user.institutionId();
        return nodes.save(n);
    }

    @PutMapping("/nodes/{id}/maintenance")
    @Transactional
    public NodeEntity nodeMaintenance(AuthUser user, @PathVariable String id, @RequestBody Map<String, String> b) {
        NodeEntity n = nodes.findById(id).orElseThrow(() -> Http.notFound("Node"));
        Http.requireSame(user.institutionId(), n.institutionId, "Node");
        n.maintenanceNote = Http.clip(b.get("note"), 200);
        nodes.save(n);
        Tx.afterCommit(() -> hub.toInstitution(user.institutionId(), "MAP_CHANGED", "nodeId", id));
        return n;
    }

    @DeleteMapping("/nodes/{id}")
    @Transactional
    public void deleteNode(AuthUser user, @PathVariable String id) {
        NodeEntity n = nodes.findById(id).orElseThrow(() -> Http.notFound("Node"));
        Http.requireSame(user.institutionId(), n.institutionId, "Node");
        edges.findByInstitutionId(user.institutionId()).stream().filter(e -> e.fromId.equals(id) || e.toId.equals(id)).forEach(edges::delete);
        nodes.delete(n);
    }

    @PostMapping("/edges")
    @Transactional
    public EdgeEntity saveEdge(AuthUser user, @RequestBody EdgeEntity e) {
        for (String nid : List.of(Http.required(e.fromId, "fromId"), Http.required(e.toId, "toId"))) {
            NodeEntity n = nodes.findById(nid).orElseThrow(() -> Http.bad("Unknown node " + nid));
            Http.requireSame(user.institutionId(), n.institutionId, "Node");
        }
        if (e.distanceMeters <= 0) throw Http.bad("distanceMeters must be positive");
        if (e.id != null) edges.findById(e.id).ifPresent(x -> Http.requireSame(user.institutionId(), x.institutionId, "Edge"));
        e.institutionId = user.institutionId();
        return edges.save(e);
    }

    /** Close or reopen a path (construction, flooding…). Routes avoid blocked edges immediately. */
    @PutMapping("/edges/{id}/blocked")
    @Transactional
    public EdgeEntity blockEdge(AuthUser user, @PathVariable Long id, @RequestBody Map<String, Boolean> b) {
        EdgeEntity e = edges.findById(id).orElseThrow(() -> Http.notFound("Edge"));
        Http.requireSame(user.institutionId(), e.institutionId, "Edge");
        e.blocked = Boolean.TRUE.equals(b.get("blocked"));
        edges.save(e);
        Tx.afterCommit(() -> hub.toInstitution(user.institutionId(), "MAP_CHANGED", "edgeId", id));
        return e;
    }

    @DeleteMapping("/edges/{id}")
    @Transactional
    public void deleteEdge(AuthUser user, @PathVariable Long id) {
        EdgeEntity e = edges.findById(id).orElseThrow(() -> Http.notFound("Edge"));
        Http.requireSame(user.institutionId(), e.institutionId, "Edge");
        edges.delete(e);
    }

    @PostMapping("/pois")
    @Transactional
    public PoiEntity savePoi(AuthUser user, @RequestBody PoiEntity p) {
        Http.required(p.id, "id");
        Http.required(p.name, "name");
        pois.findById(p.id).ifPresent(existing -> Http.requireSame(user.institutionId(), existing.institutionId, "Place"));
        if (p.nodeId != null) nodes.findById(p.nodeId).filter(n -> n.institutionId.equals(user.institutionId()))
                .orElseThrow(() -> Http.bad("Unknown node " + p.nodeId));
        p.institutionId = user.institutionId();
        return pois.save(p);
    }

    @DeleteMapping("/pois/{id}")
    @Transactional
    public void deletePoi(AuthUser user, @PathVariable String id) {
        PoiEntity p = pois.findById(id).orElseThrow(() -> Http.notFound("Place"));
        Http.requireSame(user.institutionId(), p.institutionId, "Place");
        pois.delete(p);
    }

    // ---- QR checkpoints ------------------------------------------------------------------------

    @GetMapping("/checkpoints")
    public List<Obj> listCheckpoints(AuthUser user) {
        return checkpoints.findByInstitutionId(user.institutionId()).stream()
                .map(c -> Obj.of().with("id", c.id).with("code", c.code).with("nodeId", c.nodeId).with("label", c.label).with("facing", c.facing)
                        .with("payload", "solvio://checkpoint/" + c.code)).toList();
    }

    @PostMapping("/checkpoints")
    @Transactional
    public Obj createCheckpoint(AuthUser user, @RequestBody Map<String, String> b) {
        NodeEntity n = nodes.findById(Http.required(b.get("nodeId"), "nodeId"))
                .filter(x -> x.institutionId.equals(user.institutionId())).orElseThrow(() -> Http.bad("Unknown node"));
        Checkpoint c = new Checkpoint();
        c.institutionId = user.institutionId();
        c.nodeId = n.id;
        c.label = Http.clip(b.getOrDefault("label", n.label), 80);
        c.code = InstitutionController.joinCode("Q").substring(2);
        c.facing = facingOf(b.get("facing"));
        checkpoints.save(c);
        return Obj.of().with("id", c.id).with("code", c.code).with("payload", "solvio://checkpoint/" + c.code);
    }

    /** Sets (or clears, with null) which way the sign faces. */
    @PutMapping("/checkpoints/{id}")
    @Transactional
    public Obj updateCheckpoint(AuthUser user, @PathVariable String id, @RequestBody Map<String, String> b) {
        Checkpoint c = checkpoints.findById(id).orElseThrow(() -> Http.notFound("Checkpoint"));
        Http.requireSame(user.institutionId(), c.institutionId, "Checkpoint");
        if (b.containsKey("facing")) c.facing = facingOf(b.get("facing"));
        if (b.get("label") != null && !b.get("label").isBlank()) c.label = Http.clip(b.get("label"), 80);
        checkpoints.save(c);
        return Obj.of().with("id", c.id).with("code", c.code).with("label", c.label).with("facing", c.facing);
    }

    private static Double facingOf(String raw) {
        if (raw == null || raw.isBlank()) return null;
        try {
            double d = Double.parseDouble(raw.trim());
            if (!Double.isFinite(d)) throw Http.bad("Facing must be a number of degrees");
            return ((d % 360) + 360) % 360;
        } catch (NumberFormatException e) {
            throw Http.bad("Facing must be a number of degrees");
        }
    }

    @DeleteMapping("/checkpoints/{id}")
    @Transactional
    public void deleteCheckpoint(AuthUser user, @PathVariable String id) {
        Checkpoint c = checkpoints.findById(id).orElseThrow(() -> Http.notFound("Checkpoint"));
        Http.requireSame(user.institutionId(), c.institutionId, "Checkpoint");
        checkpoints.delete(c);
    }

    // ---- Courses & enrolment -------------------------------------------------------------------

    @GetMapping("/courses")
    public List<Obj> listCourses(AuthUser user) {
        Map<String, UserAccount> teachers = new HashMap<>();
        users.findByInstitutionIdAndRole(user.institutionId(), Role.teacher).forEach(t -> teachers.put(t.id, t));
        return courses.findByInstitutionId(user.institutionId()).stream()
                .sorted(Comparator.comparing((Course c) -> c.term == null ? "" : c.term).thenComparing(c -> c.code))
                .map(c -> Obj.of().with("id", c.id).with("code", c.code).with("name", c.name).with("credits", c.credits)
                        .with("term", c.term).with("semesterNumber", c.semesterNumber).with("department", c.department)
                        .with("teacher", AcademicService.displayName(teachers.get(c.teacherId)))
                        .with("students", enrollments.findByCourseId(c.id).size())).toList();
    }

    public record CourseBody(String code, String name, Double credits, String teacherId, String department, String term,
                             Integer semesterNumber, Boolean lab, String description) {}

    @PostMapping("/courses")
    @Transactional
    public Obj createCourse(AuthUser user, @RequestBody CourseBody b) {
        Course c = new Course();
        c.institutionId = user.institutionId();
        c.code = Http.required(Http.clip(b.code(), 20), "code");
        c.name = Http.required(Http.clip(b.name(), 120), "name");
        c.credits = b.credits() == null ? 3 : b.credits();
        UserAccount t = users.findById(Http.required(b.teacherId(), "teacherId"))
                .filter(u -> u.institutionId.equals(user.institutionId()) && u.role == Role.teacher)
                .orElseThrow(() -> Http.bad("teacherId must be a teacher at this institution"));
        c.teacherId = t.id;
        c.department = Http.clip(b.department(), 80);
        c.term = b.term() == null ? academics.institution(user.institutionId()).currentTermName : Http.clip(b.term(), 40);
        String code = c.code.trim(), term = c.term;
        c.code = code;
        if (courses.findByInstitutionId(user.institutionId()).stream()
                .anyMatch(x -> x.code.equalsIgnoreCase(code) && Objects.equals(x.term, term))) {
            throw Http.conflict(code + " already exists this term.");
        }
        c.semesterNumber = b.semesterNumber() == null ? 1 : b.semesterNumber();
        c.lab = Boolean.TRUE.equals(b.lab());
        c.description = Http.clip(b.description(), 600);
        courses.save(c);
        return Obj.of().with("id", c.id).with("code", c.code);
    }

    @PostMapping("/courses/{id}/enrollments")
    @Transactional
    public Obj enroll(AuthUser user, @PathVariable String id, @RequestBody Map<String, List<String>> b) {
        Course c = ownCourse(user, id);
        int added = 0;
        for (String sid : b.getOrDefault("studentIds", List.of())) {
            Optional<UserAccount> s = users.findById(sid).filter(u -> u.institutionId.equals(user.institutionId()) && u.role == Role.student);
            if (s.isEmpty() || enrollments.existsByCourseIdAndStudentId(c.id, sid)) continue;
            Enrollment e = new Enrollment();
            e.institutionId = user.institutionId();
            e.courseId = c.id;
            e.studentId = sid;
            enrollments.save(e);
            added++;
        }
        return Obj.of().with("added", added);
    }

    /** One course with everything an admin manages on it: teacher, weekly classes and the class list. */
    @GetMapping("/courses/{id}")
    public Obj course(AuthUser user, @PathVariable String id) {
        Course c = ownCourse(user, id);
        Map<String, edu.campus.navigator.domain.PoiEntity> poiMap = academics.poisById(user.institutionId());
        UserAccount t = c.teacherId == null ? null : users.findById(c.teacherId).orElse(null);
        List<Obj> weekly = slots.findByCourseId(c.id).stream()
                .sorted(Comparator.comparingInt((ClassSlot s) -> s.weekday).thenComparing(s -> s.start))
                .map(s -> Obj.of().with("id", s.id).with("weekday", s.weekday).with("start", s.start).with("end", s.end)
                        .with("kind", s.kind).with("room", AcademicService.roomLabel(poiMap.get(s.poiId)))).toList();
        List<Obj> students = academics.usersById(enrollments.findByCourseId(c.id).stream().map(e -> e.studentId).toList()).values().stream()
                .sorted(Comparator.comparing(u -> u.name))
                .map(u -> Obj.of().with("id", u.id).with("name", u.name).with("memberNumber", u.memberNumber)
                        .with("department", u.department).with("year", u.year)).toList();
        boolean hasRecords = !attendance.findByCourseId(c.id).isEmpty() || !marks.findByCourseId(c.id).isEmpty();
        return Obj.of().with("id", c.id).with("code", c.code).with("name", c.name).with("credits", c.credits).with("lab", c.lab)
                .with("term", c.term).with("department", c.department).with("description", c.description)
                .with("teacherId", c.teacherId).with("teacher", AcademicService.displayName(t))
                .with("slots", weekly).with("students", students).with("hasRecords", hasRecords);
    }

    @PutMapping("/courses/{id}")
    @Transactional
    public Obj updateCourse(AuthUser user, @PathVariable String id, @RequestBody CourseBody b) {
        Course c = ownCourse(user, id);
        if (b.code() != null) {
            String code = Http.required(Http.clip(b.code().trim(), 20), "code");
            if (!code.equalsIgnoreCase(c.code) && courses.findByInstitutionId(user.institutionId()).stream()
                    .anyMatch(x -> !x.id.equals(c.id) && x.code.equalsIgnoreCase(code) && Objects.equals(x.term, c.term))) {
                throw Http.conflict(code + " already exists this term.");
            }
            c.code = code;
        }
        if (b.name() != null) c.name = Http.required(Http.clip(b.name(), 120), "name");
        if (b.credits() != null) {
            if (b.credits() <= 0 || b.credits() > 40) throw Http.bad("Credits must be between 0 and 40.");
            c.credits = b.credits();
        }
        if (b.department() != null) c.department = Http.clip(b.department().trim(), 80);
        if (b.description() != null) c.description = Http.clip(b.description(), 600);
        if (b.lab() != null) c.lab = b.lab();
        String oldTeacher = c.teacherId;
        if (b.teacherId() != null && !b.teacherId().equals(c.teacherId)) {
            UserAccount t = users.findById(b.teacherId())
                    .filter(u -> u.institutionId.equals(user.institutionId()) && u.role == Role.teacher)
                    .orElseThrow(() -> Http.bad("teacherId must be a teacher at this institution"));
            c.teacherId = t.id;
        }
        courses.save(c);
        // Keep the class group chat in step: its name, and the teacher who moderates it.
        groups.findFirstByCourseIdAndKind(c.id, GroupKind.course).ifPresent(g -> {
            g.name = c.code + " · " + c.name;
            if (!Objects.equals(oldTeacher, c.teacherId)) {
                g.ownerId = c.teacherId;
                if (oldTeacher != null) groupMembers.findByGroupIdAndUserId(g.id, oldTeacher).ifPresent(groupMembers::delete);
                GroupMember m = groupMembers.findByGroupIdAndUserId(g.id, c.teacherId).orElseGet(() -> {
                    GroupMember n = new GroupMember();
                    n.institutionId = c.institutionId;
                    n.groupId = g.id;
                    n.userId = c.teacherId;
                    n.lastReadAt = Instant.now();
                    return n;
                });
                m.moderator = true;
                groupMembers.save(m);
            }
            groups.save(g);
        });
        if (!Objects.equals(oldTeacher, c.teacherId)) {
            inbox.notifyOne(c.institutionId, c.teacherId, NotificationKind.announcement, "You now teach " + c.code,
                    c.name + " was assigned to you. It's in Classes.", "course:" + c.id);
        }
        return Obj.of().with("id", c.id).with("code", c.code);
    }

    /**
     * Removes a course set up by mistake. A course that already has attendance or marks can't be deleted:
     * that would silently change students' records and grades.
     */
    @DeleteMapping("/courses/{id}")
    @Transactional
    public void deleteCourse(AuthUser user, @PathVariable String id) {
        Course c = ownCourse(user, id);
        if (!attendance.findByCourseId(c.id).isEmpty() || !marks.findByCourseId(c.id).isEmpty()) {
            throw Http.conflict("This course already has attendance or marks, so deleting it would change students' records.");
        }
        slots.deleteAll(slots.findByCourseId(c.id));
        enrollments.deleteAll(enrollments.findByCourseId(c.id));
        changes.deleteAll(changes.findByCourseIdInAndDateBetween(List.of(c.id), LocalDate.of(1970, 1, 1), LocalDate.of(9999, 1, 1)));
        for (CourseWork w : work.findByCourseIdInOrderByDueAt(List.of(c.id))) {
            workStates.deleteAll(workStates.findByWorkId(w.id));
            work.delete(w);
        }
        assessments.deleteAll(assessments.findByCourseIdOrderBySortOrder(c.id));
        announcements.deleteAll(announcements.findByCourseIdInOrderByCreatedAtDesc(List.of(c.id)));
        for (ChatGroup g : groups.findByCourseId(c.id)) {
            if (g.kind == GroupKind.course) {
                groupMessages.deleteAll(groupMessages.findByGroupId(g.id));
                groupMembers.deleteAll(groupMembers.findByGroupId(g.id));
                groups.delete(g);
            } else {
                g.courseId = null; // a study group keeps going, just no longer tied to the course
                groups.save(g);
            }
        }
        courses.delete(c);
    }

    @DeleteMapping("/courses/{id}/enrollments/{studentId}")
    @Transactional
    public void unenroll(AuthUser user, @PathVariable String id, @PathVariable String studentId) {
        Course c = ownCourse(user, id);
        Enrollment e = enrollments.findByCourseIdAndStudentId(c.id, studentId).orElseThrow(() -> Http.notFound("Enrolment"));
        enrollments.delete(e);
        groups.findFirstByCourseIdAndKind(c.id, GroupKind.course)
                .flatMap(g -> groupMembers.findByGroupIdAndUserId(g.id, studentId)).ifPresent(groupMembers::delete);
        inbox.notifyOne(c.institutionId, studentId, NotificationKind.announcement, "You were removed from " + c.code,
                c.name + " is no longer on your timetable.", "timetable:" + academics.today(academics.institution(c.institutionId)));
    }

    public record SlotBody(Integer weekday, String start, String end, String poiId, String kind) {}

    @PostMapping("/courses/{id}/slots")
    @Transactional
    public ClassSlot addSlot(AuthUser user, @PathVariable String id, @RequestBody SlotBody b) {
        Course c = ownCourse(user, id);
        if (b.weekday() == null || b.weekday() < 1 || b.weekday() > 7) throw Http.bad("weekday must be 1 (Mon) … 7 (Sun)");
        String start = Http.required(b.start(), "start"), end = Http.required(b.end(), "end");
        if (!start.matches("\\d{2}:\\d{2}") || !end.matches("\\d{2}:\\d{2}") || end.compareTo(start) <= 0) {
            throw Http.bad("Use 24-hour HH:mm and end after start");
        }
        ClassSlot s = new ClassSlot();
        s.institutionId = user.institutionId();
        s.courseId = c.id;
        s.weekday = b.weekday();
        s.start = start;
        s.end = end;
        s.poiId = b.poiId() == null ? null : pois.findById(b.poiId()).filter(p -> p.institutionId.equals(user.institutionId()))
                .map(p -> p.id).orElseThrow(() -> Http.bad("Unknown room"));
        s.kind = b.kind() == null ? (c.lab ? "Lab" : "Lecture") : Http.clip(b.kind(), 30);
        return slots.save(s);
    }

    @DeleteMapping("/slots/{id}")
    @Transactional
    public void deleteSlot(AuthUser user, @PathVariable String id) {
        ClassSlot s = slots.findById(id).orElseThrow(() -> Http.notFound("Slot"));
        Http.requireSame(user.institutionId(), s.institutionId, "Slot");
        changes.deleteAll(changes.findByCourseIdInAndDateBetween(List.of(s.courseId), LocalDate.of(1970, 1, 1), LocalDate.of(9999, 1, 1))
                .stream().filter(ch -> s.id.equals(ch.slotId)).toList());
        slots.delete(s);
    }

    private Course ownCourse(AuthUser user, String id) {
        Course c = courses.findById(id).orElseThrow(() -> Http.notFound("Course"));
        Http.requireSame(user.institutionId(), c.institutionId, "Course");
        return c;
    }

    // ---- Institution announcements -------------------------------------------------------------

    @PostMapping("/announcements")
    @Transactional
    public Obj announce(AuthUser user, @RequestBody Map<String, Object> b) {
        Announcement a = new Announcement();
        a.institutionId = user.institutionId();
        a.authorId = user.id();
        a.title = Http.required(Http.clip((String) b.get("title"), 140), "title");
        a.body = Http.clip((String) b.get("body"), 2000);
        a.pinned = Boolean.TRUE.equals(b.get("pinned"));
        announcements.save(a);
        List<String> everyone = users.findAll().stream().filter(u -> u.institutionId.equals(user.institutionId()) && u.role != Role.admin)
                .map(u -> u.id).toList();
        inbox.notify(user.institutionId(), everyone, NotificationKind.announcement, a.title,
                a.body == null ? "" : (a.body.length() > 140 ? a.body.substring(0, 137) + "…" : a.body), "announcement:" + a.id);
        return Obj.of().with("id", a.id);
    }

    // ---- Transport -----------------------------------------------------------------------------

    @PostMapping("/transport/routes")
    @Transactional
    public TransportRoute saveRoute(AuthUser user, @RequestBody TransportRoute r) {
        if (r.id != null) routes.findById(r.id).ifPresent(x -> Http.requireSame(user.institutionId(), x.institutionId, "Route"));
        Http.required(r.name, "name");
        for (String s : r.stops) if (!s.matches(".+\\|\\d+")) throw Http.bad("Stops look like \"Main Gate|0\"");
        for (String d : r.departures) if (!d.matches("\\d{2}:\\d{2}")) throw Http.bad("Departures are HH:mm");
        r.institutionId = user.institutionId();
        return routes.save(r);
    }

    @DeleteMapping("/transport/routes/{id}")
    @Transactional
    public void deleteRoute(AuthUser user, @PathVariable String id) {
        TransportRoute r = routes.findById(id).orElseThrow(() -> Http.notFound("Route"));
        Http.requireSame(user.institutionId(), r.institutionId, "Route");
        routes.delete(r);
    }

    @PostMapping("/transport/notices")
    @Transactional
    public TransportNotice transportNotice(AuthUser user, @RequestBody Map<String, Object> b) {
        TransportNotice n = new TransportNotice();
        n.institutionId = user.institutionId();
        n.routeId = (String) b.get("routeId");
        n.message = Http.required(Http.clip((String) b.get("message"), 600), "message");
        int hours = b.get("hours") instanceof Number h ? h.intValue() : 12;
        n.expiresAt = Instant.now().plus(Math.max(1, Math.min(hours, 24 * 14)), ChronoUnit.HOURS);
        return notices.save(n);
    }

    // ---- Emergency & safety --------------------------------------------------------------------

    @PostMapping("/emergency/contacts")
    @Transactional
    public EmergencyContact saveContact(AuthUser user, @RequestBody EmergencyContact c) {
        if (c.id != null) contacts.findById(c.id).ifPresent(x -> Http.requireSame(user.institutionId(), x.institutionId, "Contact"));
        Http.required(c.name, "name");
        Http.required(c.phone, "phone");
        c.institutionId = user.institutionId();
        return contacts.save(c);
    }

    @DeleteMapping("/emergency/contacts/{id}")
    @Transactional
    public void deleteContact(AuthUser user, @PathVariable String id) {
        EmergencyContact c = contacts.findById(id).orElseThrow(() -> Http.notFound("Contact"));
        Http.requireSame(user.institutionId(), c.institutionId, "Contact");
        contacts.delete(c);
    }

    /** Broadcast a safety alert: pushed live to every connected device and left in everyone's inbox. */
    @PostMapping("/safety-alerts")
    @Transactional
    public SafetyAlert alert(AuthUser user, @RequestBody Map<String, Object> b) {
        SafetyAlert a = new SafetyAlert();
        a.institutionId = user.institutionId();
        a.title = Http.required(Http.clip((String) b.get("title"), 120), "title");
        a.body = Http.clip((String) b.get("body"), 1500);
        String sev = (String) b.getOrDefault("severity", "warning");
        if (!List.of("info", "warning", "critical").contains(sev)) throw Http.bad("severity is info, warning or critical");
        a.severity = sev;
        int hours = b.get("hours") instanceof Number h ? h.intValue() : 6;
        a.expiresAt = Instant.now().plus(Math.max(1, Math.min(hours, 72)), ChronoUnit.HOURS);
        a.createdBy = user.id();
        alerts.save(a);
        List<String> everyone = users.findAll().stream().filter(u -> u.institutionId.equals(user.institutionId())).map(u -> u.id).toList();
        inbox.notify(user.institutionId(), everyone, NotificationKind.safety, a.title, a.body == null ? "" : a.body, "emergency");
        Tx.afterCommit(() -> hub.toInstitution(user.institutionId(), "SAFETY_ALERT", "alert", a));
        return a;
    }

    @DeleteMapping("/safety-alerts/{id}")
    @Transactional
    public void endAlert(AuthUser user, @PathVariable String id) {
        SafetyAlert a = alerts.findById(id).orElseThrow(() -> Http.notFound("Alert"));
        Http.requireSame(user.institutionId(), a.institutionId, "Alert");
        a.expiresAt = Instant.now();
        alerts.save(a);
    }
}
