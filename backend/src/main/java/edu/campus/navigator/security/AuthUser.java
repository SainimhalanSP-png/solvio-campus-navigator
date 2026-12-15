package edu.campus.navigator.security;

import edu.campus.navigator.domain.Enums.Role;
import edu.campus.navigator.domain.UserAccount;

/** The signed-in caller, resolved from the bearer token on every request. Inject it as a controller parameter. */
public record AuthUser(String id, String institutionId, Role role, String name, UserAccount account) {
    public boolean isStudent() { return role == Role.student; }
    public boolean isTeacher() { return role == Role.teacher; }
    public boolean isAdmin() { return role == Role.admin; }
    /** Teachers and admins can moderate community content. */
    public boolean canModerate() { return role == Role.teacher || role == Role.admin; }
}
