package edu.campus.navigator.api;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import edu.campus.navigator.domain.Enums.Role;
import edu.campus.navigator.domain.Institution;
import edu.campus.navigator.domain.UserAccount;
import edu.campus.navigator.domain.UserPhoto;
import edu.campus.navigator.repo.Repositories.*;
import edu.campus.navigator.security.AuthUser;
import edu.campus.navigator.security.TokenService;
import edu.campus.navigator.security.Totp;
import edu.campus.navigator.service.AcademicService;
import edu.campus.navigator.util.Http;
import edu.campus.navigator.util.Obj;
import java.security.SecureRandom;
import java.time.Duration;
import java.time.Instant;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;
import org.springframework.http.HttpStatus;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;

/**
 * Accounts, entirely on this server: BCrypt-hashed passwords, our own signed tokens. Students may sign up
 * when the institution allows it (or with the student join code); teachers always need the teacher join
 * code an admin hands out, so nobody can self-promote into the teacher area.
 */
@RestController
@RequestMapping("/api/v1/auth")
public class AuthController {
    public static final BCryptPasswordEncoder ENCODER = new BCryptPasswordEncoder(10);
    private static final String[] COLORS = {"#2F6B5E", "#7A4E2D", "#3D5A80", "#8E3B46", "#5B5F97", "#6B705C", "#A0522D", "#33658A"};

    private final UserRepo users;
    private final InstitutionRepo institutions;
    private final TokenService tokens;
    private final ObjectMapper mapper;
    private final AcademicService academics;
    private final TaskRepo tasks; private final NoteRepo notes; private final FileRepo files; private final StudySessionRepo study;
    private final HabitRepo habits; private final SavedPlaceRepo places; private final SavedRouteRepo routes;
    private final SearchEntryRepo searches; private final InboxRepo inbox;
    private final Map<String, Deque<Instant>> failedLogins = new ConcurrentHashMap<>();
    private final SelfCourseRepo selfCourses; private final SelfAssessmentRepo selfAssessments; private final SelfClassRepo selfClasses;
    private final SelfAttendanceDayRepo selfDays; private final UserBlockRepo userBlocks; private final PersonalRecordRepo personalRecords;
    private final boolean personalAccountsEnabled;
    private final UserPhotoRepo photos;
    private final edu.campus.navigator.service.MailService mail;

    public AuthController(UserRepo users, InstitutionRepo institutions, TokenService tokens, ObjectMapper mapper,
                          AcademicService academics, TaskRepo tasks, NoteRepo notes, FileRepo files, StudySessionRepo study,
                          HabitRepo habits, SavedPlaceRepo places, SavedRouteRepo routes, SearchEntryRepo searches, InboxRepo inbox,
                          SelfCourseRepo selfCourses, SelfAssessmentRepo selfAssessments, SelfClassRepo selfClasses, SelfAttendanceDayRepo selfDays, UserBlockRepo userBlocks, PersonalRecordRepo personalRecords,
                          UserPhotoRepo photos, edu.campus.navigator.service.MailService mail,
                          @org.springframework.beans.factory.annotation.Value("${campus.personal-accounts:true}") boolean personalAccountsEnabled) {
        this.users = users; this.institutions = institutions; this.tokens = tokens; this.mapper = mapper; this.academics = academics;
        this.tasks = tasks; this.notes = notes; this.files = files; this.study = study; this.habits = habits;
        this.places = places; this.routes = routes; this.searches = searches; this.inbox = inbox;
        this.selfCourses = selfCourses; this.selfAssessments = selfAssessments; this.selfClasses = selfClasses; this.selfDays = selfDays; this.userBlocks = userBlocks; this.personalRecords = personalRecords;
        this.personalAccountsEnabled = personalAccountsEnabled;
        this.photos = photos; this.mail = mail;
    }

    public record RegisterRequest(String institutionId, Role role, String name, String email, String password, String joinCode,
                                  String department, Integer year, Integer semester, String memberNumber, String title) {}

    public record LoginRequest(String institutionId, String email, String password, String identifier, String space, String code) {}

    @PostMapping("/register")
    @Transactional
    public Obj register(@RequestBody RegisterRequest r) {
        Institution inst = institutions.findById(Http.required(r.institutionId(), "institutionId"))
                .filter(i -> !i.personalSpace).orElseThrow(() -> Http.notFound("Institution"));
        notOnSolvioYet(inst);
        if (!inst.verified) throw Http.conflict(inst.name + " is still being verified by its administrator. You can join once that's done.");
        Role role = r.role() == null ? Role.student : r.role();
        if (role == Role.admin) throw Http.forbidden("Admin accounts are created with the institution");
        if (role == Role.personal) throw Http.bad("Personal accounts are created from the Personal side of the app");
        String code = r.joinCode() == null ? "" : r.joinCode().trim();
        if (role == Role.teacher && !code.equalsIgnoreCase(inst.teacherJoinCode)) {
            throw Http.forbidden("That teacher join code isn't valid for " + inst.name + ". Ask your administrator for it.");
        }
        if (role == Role.student && !inst.openStudentSignup && !code.equalsIgnoreCase(inst.studentJoinCode)) {
            throw Http.forbidden(inst.name + " needs a student join code to sign up.");
        }
        String email = normaliseEmail(r.email());
        requireInstitutionEmail(inst, email);
        validatePassword(r.password());
        if ("memberId".equals(inst.loginWith) && (r.memberNumber() == null || r.memberNumber().isBlank())) {
            throw Http.bad(inst.name + " signs people in with their " + (role == Role.teacher ? "staff" : "student") + " ID. Enter it to sign up.");
        }
        if (r.memberNumber() != null && !r.memberNumber().isBlank()
                && users.findByInstitutionIdAndMemberNumberIgnoreCase(inst.id, r.memberNumber().trim()).isPresent()) {
            throw Http.conflict("An account with this ID already exists here. Try signing in.");
        }
        if (users.findByInstitutionIdAndEmailIgnoreCase(inst.id, email).isPresent()) {
            throw Http.conflict("An account with this email already exists here. Try signing in.");
        }
        UserAccount u = new UserAccount();
        u.institutionId = inst.id;
        u.role = role;
        u.name = Http.required(Http.clip(r.name(), 80), "name");
        u.email = email;
        u.passwordHash = ENCODER.encode(r.password());
        u.department = Http.clip(r.department(), 80);
        u.year = role == Role.student ? r.year() : null;
        u.semester = role == Role.student ? r.semester() : null;
        u.memberNumber = r.memberNumber() == null || r.memberNumber().isBlank() ? null : Http.clip(r.memberNumber().trim(), 40);
        u.title = role == Role.teacher ? Http.clip(r.title(), 20) : null;
        u.avatarColor = COLORS[Math.floorMod(email.hashCode(), COLORS.length)];
        u.calendarToken = randomToken();
        u.emailVerified = false;
        users.save(u);
        sendCode(u); // if the email can't be sent, the whole sign-up is undone
        return session(u, inst);
    }

    public record PersonalRegister(String name, String email, String password, String timezone) {}

    /**
     * A personal account: any email, no institution. It gets a private one-person space that holds only its
     * own settings, and it can only reach /personal and its own private tools, never institution areas.
     */
    @PostMapping("/register/personal")
    @Transactional
    public Obj registerPersonal(@RequestBody PersonalRegister r) {
        if (!personalAccountsEnabled) throw Http.forbidden("This server doesn't offer personal accounts.");
        String email = normaliseEmail(r.email());
        validatePassword(r.password());
        if (users.findFirstByRoleAndEmailIgnoreCase(Role.personal, email).isPresent()) {
            throw Http.conflict("You already have a personal account with this email. Try signing in.");
        }
        Institution space = new Institution();
        space.personalSpace = true;
        space.name = "Personal";
        space.timezone = InstitutionController.validZone(r.timezone());
        space.currentTermName = null;
        space.openStudentSignup = false;
        institutions.save(space);

        UserAccount u = new UserAccount();
        u.institutionId = space.id;
        u.role = Role.personal;
        u.name = Http.required(Http.clip(r.name(), 80), "name");
        u.email = email;
        u.passwordHash = ENCODER.encode(r.password());
        u.avatarColor = COLORS[Math.floorMod(email.hashCode(), COLORS.length)];
        u.calendarToken = randomToken();
        u.emailVerified = false;
        users.save(u);
        sendCode(u); // if the email can't be sent, the whole sign-up is undone
        return session(u, space);
    }

    /**
     * Two separate doors. space = "personal": a personal account, by email. Otherwise an institution account:
     * institutionId is required, and the identifier is the institution email or the student / staff ID,
     * whichever that institution uses.
     */
    @PostMapping("/login")
    public Obj login(@RequestBody LoginRequest r, jakarta.servlet.http.HttpServletRequest http) {
        // Per-network limit too, so one device can't try password after password across many accounts.
        String ipKey = "ip|" + clientIp(http);
        guardBruteForce(ipKey, 30);
        String identifier = (r.identifier() != null && !r.identifier().isBlank() ? r.identifier() : r.email());
        identifier = Http.required(identifier, "email").trim();
        boolean personal = "personal".equals(r.space());
        if (!personal && (r.institutionId() == null || r.institutionId().isBlank())) {
            throw Http.bad("Choose your institution first, or sign in to a personal account.");
        }
        String key = (personal ? "personal" : r.institutionId()) + "|" + identifier.toLowerCase(Locale.ROOT);
        guardBruteForce(key, 8);

        Optional<UserAccount> found;
        Institution inst = null;
        if (personal) {
            found = users.findFirstByRoleAndEmailIgnoreCase(Role.personal, identifier);
        } else {
            inst = institutions.findById(r.institutionId()).filter(i -> !i.personalSpace)
                    .orElseThrow(() -> Http.notFound("Institution"));
            notOnSolvioYet(inst);
            final String id = identifier, instId = inst.id;
            found = "memberId".equals(inst.loginWith) && !id.contains("@")
                    ? users.findByInstitutionIdAndMemberNumberIgnoreCase(instId, id)
                    : users.findByInstitutionIdAndEmailIgnoreCase(instId, id);
            // ID-based institutions: only admins may still use an email address.
            if ("memberId".equals(inst.loginWith) && id.contains("@")) found = found.filter(a -> a.role == Role.admin);
            // Email-based institutions: students and teachers must use an address on the institution's domain.
            if (!"memberId".equals(inst.loginWith) && !domainAllowed(inst, id)) found = found.filter(a -> a.role == Role.admin);
        }
        final String pw = r.password();
        UserAccount u = found.filter(acc -> acc.passwordHash != null && pw != null && ENCODER.matches(pw, acc.passwordHash)).orElse(null);
        if (u == null) {
            failedLogins.computeIfAbsent(key, k -> new ArrayDeque<>()).add(Instant.now());
            failedLogins.computeIfAbsent(ipKey, k -> new ArrayDeque<>()).add(Instant.now());
            String what = personal || inst == null || !"memberId".equals(inst.loginWith) ? "Email" : "ID";
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, what + " or password is incorrect");
        }
        Institution home = academics.institution(u.institutionId);
        if (!home.verified && u.role != Role.admin) {
            throw Http.conflict(home.name + " is still being verified by its administrator. You can sign in once that's done.");
        }
        if (u.totpEnabled) {
            // Password was right; now the 6-digit code from their authenticator app.
            if (r.code() == null || r.code().isBlank()) return Obj.of().with("twoFactorRequired", true);
            long step = Totp.matchStep(u.totpSecret, r.code(), Instant.now().getEpochSecond());
            if (step < 0 || step <= u.totpLastStep) {
                failedLogins.computeIfAbsent(key, k -> new ArrayDeque<>()).add(Instant.now());
                failedLogins.computeIfAbsent(ipKey, k -> new ArrayDeque<>()).add(Instant.now());
                throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, "That code isn't right. Use the current code from your authenticator app.");
            }
            u.totpLastStep = step;
            users.save(u);
        }
        failedLogins.remove(key);
        return session(u, home);
    }

    static String clientIp(jakarta.servlet.http.HttpServletRequest http) {
        return http == null ? "?" : http.getRemoteAddr();
    }

    @GetMapping("/me")
    public Obj me(AuthUser user) {
        return userDto(user.account(), academics.institution(user.institutionId()), true);
    }

    // ---- Email verification ------------------------------------------------------------

    public record CodeRequest(String code) {}

    /** Checks the 6-digit code from the email. Five wrong tries and the code stops working; send a new one. */
    @PostMapping("/verify-email")
    @Transactional
    public Obj verifyEmail(AuthUser user, @RequestBody CodeRequest body) {
        UserAccount u = users.findById(user.id()).orElseThrow();
        if (u.emailVerified) return userDto(u, academics.institution(u.institutionId), true);
        String code = body == null || body.code() == null ? "" : body.code().replaceAll("\\s", "");
        if (!code.matches("\\d{6}")) throw Http.bad("Enter the 6-digit code from the email.");
        if (u.emailCodeHash == null || u.emailCodeExpires == null || Instant.now().isAfter(u.emailCodeExpires)) {
            throw Http.bad("That code has expired. Send a new one.");
        }
        if (u.emailCodeAttempts >= 5) throw Http.bad("Too many wrong codes. Send a new one.");
        if (!ENCODER.matches(code, u.emailCodeHash)) {
            u.emailCodeAttempts++;
            users.save(u);
            int left = 5 - u.emailCodeAttempts;
            throw Http.bad(left > 0 ? "That code isn't right. " + left + (left == 1 ? " try" : " tries") + " left." : "Too many wrong codes. Send a new one.");
        }
        u.emailVerified = true;
        u.emailCodeHash = null;
        u.emailCodeExpires = null;
        u.emailCodeAttempts = 0;
        users.save(u);
        return userDto(u, academics.institution(u.institutionId), true);
    }

    @PostMapping("/verify-email/resend")
    @Transactional
    public Obj resendCode(AuthUser user) {
        UserAccount u = users.findById(user.id()).orElseThrow();
        if (u.emailVerified) return Obj.of().with("sent", false);
        if (u.emailCodeSentAt != null && u.emailCodeSentAt.isAfter(Instant.now().minusSeconds(45))) {
            throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS, "A code was just sent. Wait a few seconds before asking for another.");
        }
        sendCode(u);
        return Obj.of().with("sent", true);
    }

    private void sendCode(UserAccount u) {
        String code = String.format("%06d", new SecureRandom().nextInt(1_000_000));
        u.emailCodeHash = ENCODER.encode(code);
        u.emailCodeExpires = Instant.now().plus(Duration.ofMinutes(10));
        u.emailCodeSentAt = Instant.now();
        u.emailCodeAttempts = 0;
        users.save(u);
        mail.send(u.email, code + " is your Solvio code",
                "Hi " + u.name + ",\n\nYour Solvio verification code is " + code + ".\n\nIt works for 10 minutes. "
                        + "If you didn't just create a Solvio account, you can ignore this email; nobody can use the account without this code.\n");
    }

    // ---- Profile photo -------------------------------------------------------------------

    public record PhotoUpload(String photoBase64, String photoType) {}

    @PutMapping("/me/photo")
    @Transactional
    public Obj uploadPhoto(AuthUser user, @RequestBody PhotoUpload p) {
        if (p == null || p.photoBase64() == null || p.photoBase64().isBlank()) throw Http.bad("Choose a photo.");
        byte[] bytes;
        try {
            bytes = Base64.getDecoder().decode(p.photoBase64().replaceAll("\\s", ""));
        } catch (IllegalArgumentException e) {
            throw Http.bad("That file isn't a photo.");
        }
        if (bytes.length > 1_500_000) throw Http.bad("That photo is too large. Choose one under 1.5 MB.");
        String type = imageType(bytes);
        if (type == null) throw Http.bad("Use a JPEG, PNG or WebP photo.");
        UserPhoto ph = photos.findById(user.id()).orElseGet(UserPhoto::new);
        ph.userId = user.id();
        ph.bytes = bytes;
        ph.type = type;
        ph.updatedAt = Instant.now();
        photos.save(ph);
        UserAccount u = users.findById(user.id()).orElseThrow();
        u.photoVersion = System.currentTimeMillis();
        users.save(u);
        return userDto(u, academics.institution(u.institutionId), true);
    }

    @DeleteMapping("/me/photo")
    @Transactional
    public Obj removePhoto(AuthUser user) {
        photos.deleteById(user.id());
        UserAccount u = users.findById(user.id()).orElseThrow();
        u.photoVersion = 0;
        users.save(u);
        return userDto(u, academics.institution(u.institutionId), true);
    }

    /** Someone's photo: yours, or a person at your own institution. Personal accounts only ever see their own. */
    @GetMapping("/people/{id}/photo")
    @Transactional(readOnly = true)
    public org.springframework.http.ResponseEntity<byte[]> photo(AuthUser user, @PathVariable String id) {
        if (!id.equals(user.id())) {
            UserAccount other = users.findById(id).orElseThrow(() -> Http.notFound("Photo"));
            if (user.role() == Role.personal || !other.institutionId.equals(user.institutionId())) throw Http.notFound("Photo");
        }
        UserPhoto ph = photos.findById(id).orElseThrow(() -> Http.notFound("Photo"));
        return org.springframework.http.ResponseEntity.ok()
                .header("Content-Type", ph.type)
                .header("Cache-Control", "private, max-age=604800")
                .body(ph.bytes);
    }

    static String imageType(byte[] b) {
        if (b.length > 3 && (b[0] & 0xFF) == 0xFF && (b[1] & 0xFF) == 0xD8 && (b[2] & 0xFF) == 0xFF) return "image/jpeg";
        if (b.length > 8 && (b[0] & 0xFF) == 0x89 && b[1] == 'P' && b[2] == 'N' && b[3] == 'G') return "image/png";
        if (b.length > 12 && b[0] == 'R' && b[1] == 'I' && b[2] == 'F' && b[3] == 'F' && b[8] == 'W' && b[9] == 'E' && b[10] == 'B' && b[11] == 'P') return "image/webp";
        return null;
    }

    public record ProfileUpdate(String name, String department, Integer year, Integer semester, String title,
                                String officeLocation, String avatarColor, String memberNumber) {}

    @PutMapping("/me")
    @Transactional
    public Obj updateProfile(AuthUser user, @RequestBody ProfileUpdate p) {
        UserAccount u = users.findById(user.id()).orElseThrow();
        if (p.name() != null) u.name = Http.required(Http.clip(p.name(), 80), "name");
        if (p.department() != null) u.department = Http.clip(p.department(), 80);
        if (p.memberNumber() != null) u.memberNumber = Http.clip(p.memberNumber(), 40);
        if (p.avatarColor() != null && p.avatarColor().matches("#[0-9A-Fa-f]{6}")) u.avatarColor = p.avatarColor();
        if (u.role == Role.student) {
            if (p.year() != null) u.year = p.year();
            if (p.semester() != null) u.semester = p.semester();
        } else {
            if (p.title() != null) u.title = Http.clip(p.title(), 20);
            if (p.officeLocation() != null) u.officeLocation = Http.clip(p.officeLocation(), 80);
        }
        users.save(u);
        return userDto(u, academics.institution(u.institutionId), true);
    }

    /** Client-owned preferences blob (theme, walking speed, accessibility…), synced across devices. */
    @PutMapping("/me/preferences")
    @Transactional
    public JsonNode savePreferences(AuthUser user, @RequestBody JsonNode prefs) throws Exception {
        String json = mapper.writeValueAsString(prefs);
        if (json.length() > 20_000) throw Http.bad("Preferences too large");
        UserAccount u = users.findById(user.id()).orElseThrow();
        u.preferencesJson = json;
        users.save(u);
        return prefs;
    }

    public record PasswordChange(String currentPassword, String newPassword) {}

    @PostMapping("/change-password")
    @Transactional
    public Obj changePassword(AuthUser user, @RequestBody PasswordChange body) {
        UserAccount u = users.findById(user.id()).orElseThrow();
        if (body.currentPassword() == null || !ENCODER.matches(body.currentPassword(), u.passwordHash)) {
            throw Http.forbidden("Current password is incorrect");
        }
        validatePassword(body.newPassword());
        u.passwordHash = ENCODER.encode(body.newPassword());
        u.mustChangePassword = false;
        u.tokenVersion++; // signs out every other device
        users.save(u);
        return session(u, academics.institution(u.institutionId));
    }

    @PostMapping("/sign-out-everywhere")
    @Transactional
    public void signOutEverywhere(AuthUser user) {
        UserAccount u = users.findById(user.id()).orElseThrow();
        u.tokenVersion++;
        users.save(u);
    }

    public record DeleteRequest(String password) {}

    /**
     * Deletes the account's personal data (tasks, notes, files, habits, history…) and anonymises the
     * account. Official academic records (marks, attendance) stay with the institution, unlinked from a name.
     */
    @PostMapping("/delete-account")
    @Transactional
    public void deleteAccount(AuthUser user, @RequestBody DeleteRequest body) {
        UserAccount u = users.findById(user.id()).orElseThrow();
        if (body.password() == null || !ENCODER.matches(body.password(), u.passwordHash)) {
            throw Http.forbidden("Password is incorrect");
        }
        tasks.deleteAll(tasks.findByOwnerIdOrderByDueAt(u.id));
        notes.deleteAll(notes.findByOwnerIdOrderByUpdatedAtDesc(u.id));
        files.deleteAll(files.findByOwnerIdOrderByCreatedAtDesc(u.id));
        study.deleteAll(study.findByOwnerIdAndStartedAtAfterOrderByStartedAtDesc(u.id, Instant.EPOCH));
        habits.deleteAll(habits.findByOwnerIdAndArchivedFalse(u.id));
        places.deleteAll(places.findByOwnerIdAndKindOrderByLastUsedAtDesc(u.id, "favorite"));
        places.deleteAll(places.findByOwnerIdAndKindOrderByLastUsedAtDesc(u.id, "recent"));
        routes.deleteAll(routes.findByOwnerIdOrderByCreatedAtDesc(u.id));
        searches.deleteByOwnerId(u.id);
        inbox.deleteAll(inbox.findTop100ByUserIdOrderByCreatedAtDesc(u.id));
        selfAssessments.deleteAll(selfAssessments.findByOwnerId(u.id));
        selfClasses.deleteAll(selfClasses.findByOwnerId(u.id));
        selfDays.deleteAll(selfDays.findByOwnerId(u.id));
        personalRecords.deleteAll(personalRecords.findByOwnerIdOrderByUpdatedAtDesc(u.id));
        userBlocks.deleteAll(userBlocks.findByBlockerIdOrBlockedId(u.id, u.id));
        selfCourses.deleteAll(selfCourses.findByOwnerIdOrderByTermOrderAscNameAsc(u.id));
        photos.deleteById(u.id);
        u.photoVersion = 0;
        u.name = "Deleted user";
        u.email = "deleted-" + u.id + "@invalid";
        u.passwordHash = null;
        u.memberNumber = null;
        u.preferencesJson = null;
        u.calendarToken = randomToken();
        u.tokenVersion++;
        users.save(u);
    }

    // ---- helpers ---------------------------------------------------------------

    private Obj session(UserAccount u, Institution inst) {
        return Obj.of().with("token", tokens.issue(u.id, u.institutionId, u.role.name(), u.tokenVersion))
                .with("user", userDto(u, inst, true));
    }

    Obj userDto(UserAccount u, Institution inst, boolean self) {
        Obj o = Obj.of().with("id", u.id).with("role", u.role.name()).with("name", u.name)
                .with("displayName", AcademicService.displayName(u))
                .with("department", u.department).with("year", u.year).with("semester", u.semester)
                .with("title", u.title).with("officeLocation", u.officeLocation).with("avatarColor", u.avatarColor)
                .with("photoVersion", u.photoVersion)
                .with("space", u.role == Role.personal ? "personal" : "institution")
                .with("institution", InstitutionController.publicDto(inst));
        if (self) {
            o.with("email", u.email).with("memberNumber", u.memberNumber).with("mustChangePassword", u.mustChangePassword)
                    .with("emailVerified", u.emailVerified)
                    .with("twoFactorEnabled", u.totpEnabled)
                    .with("calendarFeedPath", u.calendarToken == null ? null : "/api/v1/calendar/" + u.calendarToken + ".ics");
            if (u.preferencesJson != null) {
                try {
                    o.with("preferences", mapper.readTree(u.preferencesJson));
                } catch (Exception ignored) { }
            }
        }
        return o;
    }

    private void guardBruteForce(String key, int limit) {
        Deque<Instant> q = failedLogins.get(key);
        if (q == null) return;
        Instant cutoff = Instant.now().minus(Duration.ofMinutes(15));
        synchronized (q) {
            while (!q.isEmpty() && q.peekFirst().isBefore(cutoff)) q.pollFirst();
            if (q.size() >= limit) throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS,
                    "Too many attempts. Wait a few minutes and try again.");
        }
    }

    /** Listed from the public catalogue, but nobody from the institution has set it up yet. */
    static void notOnSolvioYet(Institution inst) {
        if (!inst.onSolvio) {
            throw Http.conflict(inst.name + " isn't on Solvio yet. Once its administrator sets it up and adds you, you can sign in here.");
        }
    }

    /** True when the email is on one of the comma-separated domains (or a subdomain of one). */
    static boolean domainAllowed(String email, String domains) {
        int at = email == null ? -1 : email.lastIndexOf('@');
        if (at < 0) return false;
        String d = email.substring(at + 1).toLowerCase(java.util.Locale.ROOT);
        for (String x : domains.split(",")) {
            String y = x.trim().toLowerCase(java.util.Locale.ROOT);
            if (!y.isEmpty() && (d.equals(y) || d.endsWith("." + y))) return true;
        }
        return false;
    }

    /** True when the institution has no domain rule, or the address is on one of its domains (or a subdomain). */
    static boolean domainAllowed(Institution inst, String email) {
        if (inst.emailDomains == null || inst.emailDomains.isBlank()) return true;
        int at = email.lastIndexOf('@');
        if (at < 0) return false;
        String domain = email.substring(at + 1).toLowerCase(Locale.ROOT);
        for (String d : inst.emailDomains.split(",")) {
            String want = d.trim().toLowerCase(Locale.ROOT).replaceFirst("^@", "");
            if (!want.isEmpty() && (domain.equals(want) || domain.endsWith("." + want))) return true;
        }
        return false;
    }

    static void requireInstitutionEmail(Institution inst, String email) {
        if (!domainAllowed(inst, email)) {
            String first = inst.emailDomains.split(",")[0].trim().replaceFirst("^@", "");
            throw Http.bad("Use your " + inst.name + " email address (…@" + first + ").");
        }
    }

    static String normaliseEmail(String email) {
        String e = Http.required(email, "email").toLowerCase(Locale.ROOT);
        if (!e.matches("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$")) throw Http.bad("Enter a valid email address");
        return e;
    }

    static void validatePassword(String password) {
        if (password == null || password.length() < 8) throw Http.bad("Use at least 8 characters for your password");
        if (password.length() > 128) throw Http.bad("Password is too long");
    }

    public static String randomToken() {
        byte[] raw = new byte[24];
        new SecureRandom().nextBytes(raw);
        return Base64.getUrlEncoder().withoutPadding().encodeToString(raw);
    }
}
