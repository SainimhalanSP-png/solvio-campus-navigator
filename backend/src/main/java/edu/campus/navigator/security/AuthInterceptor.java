package edu.campus.navigator.security;

import edu.campus.navigator.domain.Enums.Role;
import edu.campus.navigator.domain.UserAccount;
import edu.campus.navigator.domain.AdminAudit;
import edu.campus.navigator.repo.Repositories.AdminAuditRepo;
import edu.campus.navigator.repo.Repositories.UserRepo;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import java.util.Optional;
import org.springframework.stereotype.Component;
import org.springframework.web.servlet.HandlerInterceptor;

/**
 * Authenticates every /api/v1 request (except the public sign-in / campus-picker endpoints) and enforces
 * the hard role boundary: /student/** is students only, /teacher/** teachers only, /admin/** admins only,
 * /personal/** personal accounts only, and personal accounts can't reach any institution area.
 * Controllers additionally scope every query to the caller's own id / institution.
 */
@Component
public class AuthInterceptor implements HandlerInterceptor {
    public static final String ATTR = "authUser";

    private final TokenService tokens;
    private final UserRepo users;
    private final AdminAuditRepo audit;

    public AuthInterceptor(TokenService tokens, UserRepo users, AdminAuditRepo audit) {
        this.tokens = tokens;
        this.users = users;
        this.audit = audit;
    }

    /** Every change made in the admin area (and to an admin's own 2-step settings) is recorded. */
    @Override
    public void afterCompletion(HttpServletRequest req, HttpServletResponse res, Object handler, Exception ex) {
        if ("GET".equalsIgnoreCase(req.getMethod()) || "OPTIONS".equalsIgnoreCase(req.getMethod())) return;
        String path = req.getRequestURI();
        if (!(path.startsWith("/api/v1/admin/") || path.startsWith("/api/v1/auth/2fa"))) return;
        if (!(req.getAttribute(ATTR) instanceof AuthUser u) || u.role() != Role.admin) return;
        try {
            AdminAudit a = new AdminAudit();
            a.institutionId = u.institutionId();
            a.userId = u.id();
            a.userName = u.name();
            a.method = req.getMethod();
            a.path = path.length() > 300 ? path.substring(0, 300) : path;
            a.status = res.getStatus();
            a.ip = req.getRemoteAddr();
            audit.save(a);
        } catch (Exception ignored) {
            // Never fail a request because the log couldn't be written.
        }
    }

    @Override
    public boolean preHandle(HttpServletRequest req, HttpServletResponse res, Object handler) throws Exception {
        if ("OPTIONS".equalsIgnoreCase(req.getMethod())) return true;
        String path = req.getRequestURI();
        if (isPublic(req.getMethod(), path)) return true;

        Optional<AuthUser> user = resolve(bearer(req));
        if (user.isEmpty()) {
            res.sendError(HttpServletResponse.SC_UNAUTHORIZED, "Sign in required");
            return false;
        }
        AuthUser u = user.get();
        Role needed = path.startsWith("/api/v1/student/") ? Role.student
                : path.startsWith("/api/v1/teacher/") ? Role.teacher
                : path.startsWith("/api/v1/admin/") ? Role.admin
                : null;
        if (needed != null && u.role() != needed) {
            res.sendError(HttpServletResponse.SC_FORBIDDEN, "This area is only for " + needed + "s");
            return false;
        }
        // Personal and institution sides never meet. A personal account reaches only its own personal
        // academics, its private tools (/me) and its account (/auth). Institution accounts never reach /personal.
        boolean personalArea = path.startsWith("/api/v1/personal/");
        if (u.role() == Role.personal && !(personalArea || path.startsWith("/api/v1/me/") || path.startsWith("/api/v1/auth/"))) {
            res.sendError(HttpServletResponse.SC_FORBIDDEN, "Personal accounts can't open institution areas");
            return false;
        }
        if (u.role() != Role.personal && personalArea) {
            res.sendError(HttpServletResponse.SC_FORBIDDEN, "This area is only for personal accounts");
            return false;
        }
        // A new account opens nothing until its email is confirmed with the 6-digit code.
        if (!u.account().emailVerified && !unverifiedAllowed(req.getMethod(), path)) {
            res.sendError(HttpServletResponse.SC_FORBIDDEN, "Verify your email to continue. Enter the 6-digit code we sent you.");
            return false;
        }
        req.setAttribute(ATTR, u);
        touch(u, path);
        return true;
    }

    /** Last write of "last seen" per person, so at most one database write a minute per person. */
    private final java.util.concurrent.ConcurrentHashMap<String, java.time.Instant> seen = new java.util.concurrent.ConcurrentHashMap<>();

    /** Marks the person as active now. The phone's background inbox check doesn't count: that isn't the person. */
    private void touch(AuthUser u, String path) {
        if (path.startsWith("/api/v1/me/notifications/new") || path.startsWith("/api/v1/me/push")) return;
        java.time.Instant now = java.time.Instant.now(), last = seen.get(u.id());
        if (last != null && last.isAfter(now.minusSeconds(60))) return;
        seen.put(u.id(), now);
        try {
            users.findById(u.id()).ifPresent(acc -> {
                acc.lastSeenAt = now;
                users.save(acc);
            });
        } catch (RuntimeException ignored) {
            // Never fail a request because "last seen" couldn't be saved.
        }
    }

    public Optional<AuthUser> resolve(String token) {
        return tokens.verify(token).flatMap(c -> users.findById(c.userId())
                .filter(acc -> acc.tokenVersion == c.version() && acc.institutionId.equals(c.institutionId()))
                .map(AuthInterceptor::toAuthUser));
    }

    static AuthUser toAuthUser(UserAccount a) {
        return new AuthUser(a.id, a.institutionId, a.role, a.name, a);
    }

    private static String bearer(HttpServletRequest req) {
        String h = req.getHeader("Authorization");
        if (h != null && h.regionMatches(true, 0, "Bearer ", 0, 7)) return h.substring(7).trim();
        return null;
    }

    private static boolean unverifiedAllowed(String method, String path) {
        return (path.equals("/api/v1/auth/me") && "GET".equals(method))
                || path.startsWith("/api/v1/auth/verify-email")
                || path.equals("/api/v1/auth/delete-account")
                || path.equals("/api/v1/auth/sign-out-everywhere")
                || path.startsWith("/api/v1/me/push");
    }

    private static boolean isPublic(String method, String path) {
        if (!path.startsWith("/api/v1/")) return true;
        return path.equals("/api/v1/health")
                || path.startsWith("/api/v1/auth/login")
                || path.startsWith("/api/v1/auth/register")
                || path.startsWith("/api/v1/calendar/")            // .ics feed, secured by its own secret token
                || (path.equals("/api/v1/institutions") && ("GET".equals(method) || "POST".equals(method)))
                || (path.startsWith("/api/v1/institutions/") && "GET".equals(method));
    }
}
