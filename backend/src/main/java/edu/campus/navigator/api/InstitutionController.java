package edu.campus.navigator.api;

import edu.campus.navigator.domain.Enums.Role;
import edu.campus.navigator.domain.Institution;
import edu.campus.navigator.domain.UserAccount;
import edu.campus.navigator.repo.Repositories.InstitutionRepo;
import edu.campus.navigator.repo.Repositories.UserRepo;
import edu.campus.navigator.security.TokenService;
import edu.campus.navigator.util.Http;
import edu.campus.navigator.util.Obj;
import java.time.ZoneId;
import java.util.*;
import org.springframework.data.domain.PageRequest;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

/** Campus picker (public) and self-service onboarding of a brand-new institution. */
@RestController
@RequestMapping("/api/v1/institutions")
public class InstitutionController {
    private final InstitutionRepo institutions;
    private final UserRepo users;
    private final TokenService tokens;

    @org.springframework.beans.factory.annotation.Autowired private edu.campus.navigator.service.OsmImporter osm;
    private static final java.util.concurrent.ExecutorService MAP_IMPORTS = java.util.concurrent.Executors.newSingleThreadExecutor(r -> {
        Thread t = new Thread(r, "first-map-import");
        t.setDaemon(true);
        return t;
    });

    public InstitutionController(InstitutionRepo institutions, UserRepo users, TokenService tokens) {
        this.institutions = institutions; this.users = users; this.tokens = tokens;
    }

    /**
     * Search by name or city, or list one country (and optionally one state/region; "" means "no region").
     * Institutions already on Solvio come first. Personal spaces are never listed.
     */
    @GetMapping
    public List<Obj> search(@RequestParam(name = "q", required = false) String q,
                            @RequestParam(required = false) String country, @RequestParam(required = false) String region,
                            @RequestParam(defaultValue = "100") int limit) {
        String like = "%" + (q == null ? "" : q.trim().toLowerCase(Locale.ROOT)) + "%";
        PageRequest page = PageRequest.of(0, Math.max(1, Math.min(limit, 500)));
        List<Institution> found;
        if (!blank(country) && region != null) {
            found = institutions.inRegion(country.trim().toLowerCase(Locale.ROOT), region.trim().toLowerCase(Locale.ROOT), like, page);
        } else if (!blank(country)) {
            found = institutions.inCountry(country.trim().toLowerCase(Locale.ROOT), like, page);
        } else if (q != null && !q.isBlank()) {
            found = institutions.search(like, page);
        } else {
            found = institutions.search("%", page);
        }
        return found.stream().map(InstitutionController::publicDto).toList();
    }

    private volatile List<Obj> directoryCache;
    private volatile long directoryAt;

    /** Countries, and the states/regions within each, with how many institutions (and how many are on Solvio). */
    @GetMapping("/directory")
    public List<Obj> directory() {
        if (directoryCache != null && System.currentTimeMillis() - directoryAt < 5 * 60_000) return directoryCache;
        Map<String, TreeMap<String, long[]>> byCountry = new TreeMap<>(String.CASE_INSENSITIVE_ORDER);
        for (Object[] row : institutions.directoryCounts()) {
            String c = blank((String) row[0]) ? "Other" : ((String) row[0]).trim();
            String r = row[1] == null ? "" : ((String) row[1]).trim();
            long[] n = byCountry.computeIfAbsent(c, k -> new TreeMap<>(String.CASE_INSENSITIVE_ORDER)).computeIfAbsent(r, k -> new long[2]);
            n[0] += ((Number) row[2]).longValue();
            n[1] += row[3] == null ? 0 : ((Number) row[3]).longValue();
        }
        List<Obj> out = new ArrayList<>();
        byCountry.forEach((c, regions) -> out.add(Obj.of().with("country", c)
                .with("institutions", regions.values().stream().mapToLong(x -> x[0]).sum())
                .with("onSolvio", regions.values().stream().mapToLong(x -> x[1]).sum())
                .with("regions", regions.entrySet().stream()
                        .map(e -> Obj.of().with("region", e.getKey()).with("institutions", e.getValue()[0]).with("onSolvio", e.getValue()[1])).toList())));
        directoryCache = out;
        directoryAt = System.currentTimeMillis();
        return out;
    }

    void forgetDirectory() { directoryCache = null; }

    @GetMapping("/{id}")
    public Obj get(@PathVariable String id) {
        return publicDto(institutions.findById(id).filter(i -> !i.personalSpace).orElseThrow(() -> Http.notFound("Institution")));
    }

    private static boolean blank(String s) { return s == null || s.isBlank(); }
    private static String nz(String s) { return s == null ? "" : s.trim(); }

    public record CreateInstitution(String name, String shortName, String city, String country, String region, String timezone,
                                    String adminName, String adminEmail, String adminPassword, String termName,
                                    String emailDomains, String loginWith, String claimId,
                                    String kind, String address, String website, Double latitude, Double longitude, Integer mapRadius,
                                    Double maxGradePoints, Double attendanceTarget, Double degreeCredits, String termStart, String termEnd,
                                    Boolean openStudentSignup, String avatarStyle) {}

    /** Grade scales for the common grade-point systems (letter:minimum %:points). Admins can edit them later. */
    static String scaleFor(double max) {
        if (max == 4) return "A:93:4,A-:90:3.7,B+:87:3.3,B:83:3,B-:80:2.7,C+:77:2.3,C:73:2,C-:70:1.7,D:60:1,F:0:0";
        if (max == 5) return "A:90:5,B:80:4,C:70:3,D:60:2,E:50:1,F:0:0";
        return Institution.DEFAULT_SCALE;
    }

    private static <T> T need(T v, String what) {
        if (v == null || (v instanceof String s && s.isBlank())) throw Http.bad(what + " is required.");
        return v;
    }

    /**
     * Every setting an institution needs, checked strictly, for both a listed institution being claimed and
     * one that isn't in the catalogue (whose details all come from the person setting it up).
     */
    private void applySetup(Institution inst, CreateInstitution r, String adminEmail) {
        inst.name = Http.clip(need(r.name(), "The institution's full name").trim(), 120);
        inst.shortName = Http.clip(need(r.shortName(), "A short name").trim(), 30);
        inst.kind = Http.clip(need(r.kind(), "The type of institution").trim(), 40);
        inst.country = Http.clip(need(r.country(), "Country").trim(), 80);
        inst.region = Http.clip(need(r.region(), "State, province or region").trim(), 80);
        inst.city = Http.clip(need(r.city(), "City").trim(), 80);
        inst.address = Http.clip(need(r.address(), "Street address").trim(), 300);
        String site = need(r.website(), "Official website").trim();
        if (!site.matches("(?i)^https?://.*")) site = "https://" + site;
        if (!site.matches("(?i)^https?://[a-z0-9-]+(\\.[a-z0-9-]+)+(:[0-9]+)?(/\\S*)?$")) throw Http.bad("That website address doesn't look right, e.g. https://www.example.edu");
        inst.website = Http.clip(site, 300);
        double lat = need(r.latitude(), "The campus location"), lng = need(r.longitude(), "The campus location");
        if (Math.abs(lat) > 90 || Math.abs(lng) > 180 || (lat == 0 && lng == 0)) throw Http.bad("That campus location isn't valid.");
        inst.latitude = lat;
        inst.longitude = lng;
        inst.timezone = validZone(need(r.timezone(), "Time zone"));
        inst.loginWith = "memberId".equals(need(r.loginWith(), "Sign-in method")) ? "memberId" : "email";
        inst.emailDomains = need(cleanDomains(r.emailDomains()), "The institution's email domains");
        if (!AuthController.domainAllowed(adminEmail, inst.emailDomains)) {
            throw Http.bad("Your email must be on one of the institution's domains (" + String.join(", ", inst.emailDomains.split(",")) + ").");
        }
        double max = need(r.maxGradePoints(), "Grading scale");
        if (max != 4 && max != 5 && max != 10) throw Http.bad("Pick a 4, 5 or 10-point grading scale.");
        inst.maxGradePoints = max;
        inst.gradeScale = scaleFor(max);
        double att = need(r.attendanceTarget(), "Minimum attendance");
        if (att < 0 || att > 100) throw Http.bad("Minimum attendance must be between 0 and 100%.");
        inst.attendanceTarget = att;
        double credits = need(r.degreeCredits(), "Credits needed for a degree");
        if (credits < 1 || credits > 1000) throw Http.bad("Credits needed for a degree must be between 1 and 1000.");
        inst.degreeCredits = credits;
        inst.currentTermName = Http.clip(need(r.termName(), "Current term's name").trim(), 40);
        try {
            inst.termStart = java.time.LocalDate.parse(need(r.termStart(), "Term start date"));
            inst.termEnd = java.time.LocalDate.parse(need(r.termEnd(), "Term end date"));
        } catch (java.time.format.DateTimeParseException e) {
            throw Http.bad("Term dates must look like 2026-07-01.");
        }
        if (!inst.termEnd.isAfter(inst.termStart)) throw Http.bad("The term must end after it starts.");
        inst.openStudentSignup = need(r.openStudentSignup(), "Whether students can join with a code");
        // Everyone shows their own uploaded photo, or the first letters of their name.
        inst.avatarStyle = "initials";
    }

    /**
     * Any school can set itself up: creates the institution and its first admin account, and returns the
     * join codes the admin hands to students and teachers. The campus map is then added via /admin.
     */
    @PostMapping
    @Transactional
    public Obj create(@RequestBody CreateInstitution r) {
        Institution inst;
        String adminEmail = AuthController.normaliseEmail(r.adminEmail());
        if (r.claimId() != null && !r.claimId().isBlank()) {
            // Setting up a real institution that is already listed from the public catalogue.
            inst = institutions.findById(r.claimId()).filter(i -> !i.personalSpace).orElseThrow(() -> Http.notFound("Institution"));
            if (inst.onSolvio) throw Http.conflict(inst.name + " is already on Solvio. Ask its administrator to add you.");
            String listed = inst.emailDomains;
            if (listed != null && !listed.isBlank() && !AuthController.domainAllowed(adminEmail, listed)) {
                throw Http.bad("To set up " + inst.name + ", use your official email on " + String.join(" or ", listed.split(",")) + ".");
            }
            applySetup(inst, r, adminEmail);
            inst.onSolvio = true;
        } else {
            // Not in the catalogue: everything comes from the person setting it up, and all of it is required.
            inst = new Institution();
            applySetup(inst, r, adminEmail);
            String n = inst.name.toLowerCase(Locale.ROOT);
            for (Institution same : institutions.search(n, PageRequest.of(0, 20))) {
                if (same.name.equalsIgnoreCase(inst.name) && Objects.equals(same.country, inst.country)) {
                    throw Http.conflict(same.name + " is already listed" + (same.onSolvio ? " and on Solvio. Ask its administrator to add you."
                            : ". Find it in the list and choose \"I manage IT or administration here\" to set it up."));
                }
            }
            String domain = inst.emailDomains.split(",")[0];
            for (Institution other : institutions.findAll()) {
                if (other.onSolvio && !other.personalSpace && other.emailDomains != null && Arrays.asList(other.emailDomains.split(",")).contains(domain)) {
                    throw Http.conflict(other.name + " already uses " + domain + " on Solvio. Ask its administrator to add you.");
                }
            }
        }
        // New on Solvio: locked to everyone but the admin until they prove they run it (see SecurityController).
        inst.verified = false;
        inst.verifyToken = "solvio-verification=" + AuthController.randomToken().replaceAll("[^A-Za-z0-9]", "").substring(0, 24);
        inst.studentJoinCode = joinCode("S");
        inst.teacherJoinCode = joinCode("T");
        institutions.save(inst);

        UserAccount admin = new UserAccount();
        admin.institutionId = inst.id;
        admin.role = Role.admin;
        admin.name = Http.required(Http.clip(r.adminName(), 80), "adminName");
        admin.email = adminEmail;
        AuthController.validatePassword(r.adminPassword());
        admin.passwordHash = AuthController.ENCODER.encode(r.adminPassword());
        admin.avatarColor = "#3D5A80";
        admin.calendarToken = AuthController.randomToken();
        users.save(admin);
        forgetDirectory();
        // Load the campus map (paths, buildings, doors) from OpenStreetMap in the background, so it's ready
        // when the admin opens it. If that fails, the admin can retry from Manage → Map & lifts.
        final String instId = inst.id;
        final int radius = r.mapRadius() == null ? 700 : Math.max(150, Math.min(2500, r.mapRadius()));
        edu.campus.navigator.service.Tx.afterCommit(() -> MAP_IMPORTS.submit(() -> {
            try {
                institutions.findById(instId).ifPresent(i -> osm.importCampus(i, radius));
            } catch (Exception e) {
                org.slf4j.LoggerFactory.getLogger(InstitutionController.class).warn("First map import failed: {}", e.getMessage());
            }
        }));

        return Obj.of().with("institution", adminDto(inst))
                .with("token", tokens.issue(admin.id, inst.id, admin.role.name(), admin.tokenVersion));
    }

    static String validZone(String tz) {
        if (tz == null || tz.isBlank()) return "UTC";
        try {
            return ZoneId.of(tz.trim()).getId();
        } catch (Exception e) {
            throw Http.bad("Unknown timezone '" + tz + "'. Use an IANA name such as Europe/London.");
        }
    }

    /** "@Uni.edu, student.uni.edu" -> "uni.edu,student.uni.edu"; null when empty. */
    static String cleanDomains(String raw) {
        if (raw == null || raw.isBlank()) return null;
        List<String> out = new ArrayList<>();
        for (String d : raw.split("[,\\s]+")) {
            String x = d.trim().toLowerCase(Locale.ROOT).replaceFirst("^@", "");
            if (x.isEmpty()) continue;
            if (!x.matches("[a-z0-9-]+(\\.[a-z0-9-]+)+")) throw Http.bad("'" + d.trim() + "' doesn't look like an email domain, e.g. uni.edu");
            out.add(x);
        }
        return out.isEmpty() ? null : String.join(",", out);
    }

    static String joinCode(String prefix) {
        return prefix + "-" + AuthController.randomToken().replaceAll("[^A-Za-z0-9]", "").substring(0, 8).toUpperCase(Locale.ROOT);
    }

    public static Obj publicDto(Institution i) {
        return Obj.of().with("id", i.id).with("name", i.name).with("shortName", i.shortName).with("city", i.city)
                .with("country", i.country).with("region", i.region).with("timezone", i.timezone)
                .with("emailDomains", i.emailDomains == null ? List.of() : List.of(i.emailDomains.split(",")))
                .with("loginWith", i.loginWith == null ? "email" : i.loginWith).with("attendanceTarget", i.attendanceTarget)
                .with("maxGradePoints", i.maxGradePoints).with("currentTerm", i.currentTermName)
                .with("termStart", i.termStart == null ? null : i.termStart.toString())
                .with("termEnd", i.termEnd == null ? null : i.termEnd.toString())
                .with("openStudentSignup", i.openStudentSignup)
                .with("onSolvio", i.onSolvio).with("website", i.website)
                .with("latitude", i.latitude).with("longitude", i.longitude)
                .with("kind", i.kind).with("address", i.address).with("avatarStyle", i.avatarStyle == null ? "generated" : i.avatarStyle);
    }

    public static Obj adminDto(Institution i) {
        return publicDto(i).with("studentJoinCode", i.studentJoinCode).with("teacherJoinCode", i.teacherJoinCode)
                .with("gradeScale", i.gradeScale).with("degreeCredits", i.degreeCredits)
                .with("bounds", Obj.of().with("minX", i.boundsMinX).with("minY", i.boundsMinY)
                        .with("maxX", i.boundsMaxX).with("maxY", i.boundsMaxY))
                .with("mapImportedAt", i.mapImportedAt)
                .with("verified", i.verified).with("verifyToken", i.verified ? null : i.verifyToken)
                .with("kind", i.kind).with("address", i.address);
    }
}
