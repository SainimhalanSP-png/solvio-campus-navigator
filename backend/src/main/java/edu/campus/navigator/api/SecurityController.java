package edu.campus.navigator.api;

import edu.campus.navigator.domain.Enums.Role;
import edu.campus.navigator.domain.Institution;
import edu.campus.navigator.domain.UserAccount;
import edu.campus.navigator.repo.Repositories.AdminAuditRepo;
import edu.campus.navigator.repo.Repositories.InstitutionRepo;
import edu.campus.navigator.repo.Repositories.UserRepo;
import edu.campus.navigator.security.AuthUser;
import edu.campus.navigator.security.Totp;
import edu.campus.navigator.service.AcademicService;
import edu.campus.navigator.util.Http;
import edu.campus.navigator.util.Obj;
import java.net.URI;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.time.Instant;
import java.util.*;
import javax.naming.directory.Attribute;
import javax.naming.directory.Attributes;
import javax.naming.directory.InitialDirContext;
import org.springframework.data.domain.PageRequest;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

/**
 * Keeps the admin area for real administrators:
 * <ul>
 *   <li>2-step sign-in with any authenticator app (codes from {@link Totp});</li>
 *   <li>proof that the person who set an institution up actually runs it: a DNS TXT record on its email
 *       domain, or a file on its official website. Until then only admins can sign in there;</li>
 *   <li>a log of every change made in the admin area.</li>
 * </ul>
 */
@RestController
@RequestMapping("/api/v1")
public class SecurityController {
    private final UserRepo users;
    private final InstitutionRepo institutions;
    private final AdminAuditRepo audit;
    private final AcademicService academics;
    private final edu.campus.navigator.security.TokenService tokens;
    private final HttpClient http = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(8)).followRedirects(HttpClient.Redirect.NORMAL).build();

    public SecurityController(UserRepo users, InstitutionRepo institutions, AdminAuditRepo audit, AcademicService academics,
                              edu.campus.navigator.security.TokenService tokens) {
        this.tokens = tokens;
        this.users = users;
        this.institutions = institutions;
        this.audit = audit;
        this.academics = academics;
    }

    // ---- 2-step sign-in ------------------------------------------------------------------------

    private UserAccount admin(AuthUser user) {
        if (user.role() != Role.admin) throw Http.forbidden("2-step sign-in is for administrators.");
        return users.findById(user.id()).orElseThrow(() -> Http.notFound("Account"));
    }

    /** Starts setting up: a new secret, shown once as a QR code / key to add to an authenticator app. */
    @PostMapping("/auth/2fa/setup")
    @Transactional
    public Obj setup(AuthUser user) {
        UserAccount u = admin(user);
        if (u.totpEnabled) throw Http.conflict("2-step sign-in is already on. Turn it off first to move it to a new phone.");
        u.totpSecret = Totp.newSecret();
        users.save(u);
        Institution inst = academics.institution(u.institutionId);
        String label = URLEncoder.encode("Solvio (" + (inst.shortName == null ? inst.name : inst.shortName) + "):" + u.email, StandardCharsets.UTF_8).replace("+", "%20");
        String uri = "otpauth://totp/" + label + "?secret=" + u.totpSecret + "&issuer=Solvio&digits=6&period=30";
        return Obj.of().with("secret", u.totpSecret).with("uri", uri);
    }

    public record CodeBody(String code, String password) {}

    /** Finishes setting up: the first code from the app proves it was added correctly. */
    @PostMapping("/auth/2fa/enable")
    @Transactional
    public Obj enable(AuthUser user, @RequestBody CodeBody b) {
        UserAccount u = admin(user);
        if (u.totpSecret == null) throw Http.bad("Start the set-up first.");
        long step = Totp.matchStep(u.totpSecret, b.code(), Instant.now().getEpochSecond());
        if (step < 0) throw Http.bad("That code isn't right. Check your phone's time is set automatically, then try the current code.");
        u.totpEnabled = true;
        u.totpLastStep = step;
        // Sign out everywhere else: other sessions were opened without the second step.
        u.tokenVersion++;
        users.save(u);
        return Obj.of().with("enabled", true).with("token", tokens.issue(u.id, u.institutionId, u.role.name(), u.tokenVersion));
    }

    /** Turning it off needs both the password and a current code, so a borrowed phone or session can't. */
    @PostMapping("/auth/2fa/disable")
    @Transactional
    public Obj disable(AuthUser user, @RequestBody CodeBody b) {
        UserAccount u = admin(user);
        if (!u.totpEnabled) return Obj.of().with("enabled", false);
        if (b.password() == null || !AuthController.ENCODER.matches(b.password(), u.passwordHash)) throw Http.forbidden("Password is incorrect.");
        if (Totp.matchStep(u.totpSecret, b.code(), Instant.now().getEpochSecond()) < 0) throw Http.forbidden("That code isn't right.");
        u.totpEnabled = false;
        u.totpSecret = null;
        users.save(u);
        return Obj.of().with("enabled", false);
    }

    // ---- Proving the institution is yours ------------------------------------------------------

    @GetMapping("/admin/verification")
    public Obj verification(AuthUser user) {
        Institution i = academics.institution(user.institutionId());
        List<String> domains = i.emailDomains == null ? List.of() : List.of(i.emailDomains.split(","));
        return Obj.of().with("verified", i.verified).with("token", i.verified ? null : i.verifyToken)
                .with("domains", domains).with("website", i.website)
                .with("fileUrl", i.website == null ? null : i.website.replaceAll("/+$", "") + "/.well-known/solvio-verification.txt");
    }

    /** Looks for the token in DNS (TXT on any of the email domains) and on the website. */
    @PostMapping("/admin/verification/check")
    @Transactional
    public Obj check(AuthUser user) {
        Institution i = academics.institution(user.institutionId());
        if (i.verified) return Obj.of().with("verified", true);
        List<String> tried = new ArrayList<>();
        String found = null;
        for (String d : i.emailDomains == null ? new String[0] : i.emailDomains.split(",")) {
            tried.add("DNS TXT on " + d);
            if (dnsHas(d.trim(), i.verifyToken)) {
                found = "DNS record on " + d.trim();
                break;
            }
        }
        if (found == null && i.website != null) {
            // The old file name (from before the app was called Solvio) still counts.
            for (String name : List.of("solvio-verification.txt", "quad-verification.txt")) {
                String url = i.website.replaceAll("/+$", "") + "/.well-known/" + name;
                tried.add(url);
                if (fileHas(url, i.verifyToken)) { found = "file on " + i.website; break; }
            }
        }
        if (found == null) {
            return Obj.of().with("verified", false).with("tried", tried)
                    .with("message", "We couldn't find the code yet. DNS changes can take up to an hour to appear.");
        }
        i.verified = true;
        institutions.save(i);
        return Obj.of().with("verified", true).with("via", found);
    }

    private static boolean dnsHas(String domain, String token) {
        if (!domain.matches("[a-z0-9.-]+")) return false;
        try {
            Hashtable<String, String> env = new Hashtable<>();
            env.put("java.naming.factory.initial", "com.sun.jndi.dns.DnsContextFactory");
            env.put("com.sun.jndi.dns.timeout.initial", "3000");
            env.put("com.sun.jndi.dns.timeout.retries", "1");
            Attributes attrs = new InitialDirContext(env).getAttributes("dns:/" + domain, new String[]{"TXT"});
            Attribute txt = attrs.get("TXT");
            if (txt == null) return false;
            for (int k = 0; k < txt.size(); k++) {
                if (String.valueOf(txt.get(k)).replace("\"", "").contains(token)) return true;
            }
        } catch (Exception ignored) { }
        return false;
    }

    private boolean fileHas(String url, String token) {
        try {
            URI u = URI.create(url);
            if (!"https".equalsIgnoreCase(u.getScheme()) && !"http".equalsIgnoreCase(u.getScheme())) return false;
            HttpResponse<String> r = http.send(HttpRequest.newBuilder(u).timeout(Duration.ofSeconds(10))
                    .header("User-Agent", "Solvio/1.0 (institution verification)").GET().build(), HttpResponse.BodyHandlers.ofString());
            return r.statusCode() == 200 && r.body().length() < 10_000 && r.body().contains(token);
        } catch (Exception e) {
            return false;
        }
    }

    // ---- Audit log ------------------------------------------------------------------------------

    @GetMapping("/admin/audit")
    public List<Obj> auditLog(AuthUser user, @RequestParam(defaultValue = "200") int limit) {
        return audit.findByInstitutionIdOrderByCreatedAtDesc(user.institutionId(), PageRequest.of(0, Math.max(1, Math.min(500, limit)))).stream()
                .map(a -> Obj.of().with("at", a.createdAt).with("who", a.userName).with("method", a.method)
                        .with("what", describe(a.method, a.path)).with("path", a.path).with("ok", a.status < 400).with("ip", a.ip))
                .toList();
    }

    /** "DELETE /api/v1/admin/courses/x" → "Deleted a course", so the log reads like a history, not a server log. */
    static String describe(String method, String path) {
        String[] parts = path.replaceFirst("^/api/v1/", "").split("/");
        for (int i = 1; i < parts.length; i++) {
            if (ID_AFTER.contains(parts[i - 1])) parts[i] = "{id}";
        }
        String p = String.join("/", parts);
        String key = method + " " + p;
        String known = DESCRIPTIONS.get(key);
        if (known != null) return known;
        if (p.startsWith("auth/2fa")) return "Changed 2-step sign-in";
        String area = p.replaceFirst("^admin/", "").replace("/{id}", "").replace('/', ' ').replace('-', ' ');
        return switch (method) {
            case "POST" -> "Added to " + area;
            case "PUT", "PATCH" -> "Changed " + area;
            case "DELETE" -> "Removed from " + area;
            default -> method + " " + area;
        };
    }

    /** Path segments that are followed by a record's id. */
    private static final java.util.Set<String> ID_AFTER = java.util.Set.of(
            "courses", "enrollments", "slots", "safety-alerts", "routes", "contacts", "checkpoints", "nodes", "edges", "pois");

    private static final java.util.Map<String, String> DESCRIPTIONS = java.util.Map.ofEntries(
            java.util.Map.entry("POST auth/2fa/enable", "Turned on 2-step sign-in"),
            java.util.Map.entry("POST auth/2fa/disable", "Turned off 2-step sign-in"),
            java.util.Map.entry("POST auth/2fa/setup", "Started 2-step sign-in set-up"),
            java.util.Map.entry("POST admin/map/import-osm", "Loaded the map from OpenStreetMap"),
            java.util.Map.entry("POST admin/institution/rotate-codes", "Changed the join codes"),
            java.util.Map.entry("POST admin/verification/check", "Checked institution verification"),
            java.util.Map.entry("PUT admin/institution", "Changed institution settings"),
            java.util.Map.entry("POST admin/users", "Added people"),
            java.util.Map.entry("POST admin/courses", "Created a course"),
            java.util.Map.entry("PUT admin/courses/{id}", "Edited a course"),
            java.util.Map.entry("DELETE admin/courses/{id}", "Deleted a course"),
            java.util.Map.entry("POST admin/courses/{id}/enrollments", "Enrolled students in a course"),
            java.util.Map.entry("DELETE admin/courses/{id}/enrollments/{id}", "Removed a student from a course"),
            java.util.Map.entry("POST admin/courses/{id}/slots", "Added a weekly class"),
            java.util.Map.entry("DELETE admin/slots/{id}", "Removed a weekly class"),
            java.util.Map.entry("POST admin/announcements", "Sent an announcement"),
            java.util.Map.entry("POST admin/safety-alerts", "Sent a safety alert"),
            java.util.Map.entry("DELETE admin/safety-alerts/{id}", "Ended a safety alert"),
            java.util.Map.entry("POST admin/transport/notices", "Posted a transport notice"),
            java.util.Map.entry("POST admin/transport/routes", "Added a transport route"),
            java.util.Map.entry("DELETE admin/transport/routes/{id}", "Removed a transport route"),
            java.util.Map.entry("POST admin/emergency/contacts", "Added an emergency contact"),
            java.util.Map.entry("DELETE admin/emergency/contacts/{id}", "Removed an emergency contact"),
            java.util.Map.entry("POST admin/checkpoints", "Added a QR checkpoint"),
            java.util.Map.entry("PUT admin/checkpoints/{id}", "Changed a QR checkpoint"),
            java.util.Map.entry("DELETE admin/checkpoints/{id}", "Removed a QR checkpoint"),
            java.util.Map.entry("PUT admin/nodes/{id}/maintenance", "Changed a lift's maintenance status"),
            java.util.Map.entry("POST admin/nodes", "Added a map point"),
            java.util.Map.entry("DELETE admin/nodes/{id}", "Removed a map point"),
            java.util.Map.entry("POST admin/edges", "Added a path"),
            java.util.Map.entry("PUT admin/edges/{id}/blocked", "Opened or closed a path"),
            java.util.Map.entry("DELETE admin/edges/{id}", "Removed a path"),
            java.util.Map.entry("POST admin/pois", "Added a place"),
            java.util.Map.entry("DELETE admin/pois/{id}", "Removed a place"));
}
