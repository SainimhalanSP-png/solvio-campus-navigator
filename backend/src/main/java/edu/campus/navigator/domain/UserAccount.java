package edu.campus.navigator.domain;

import com.fasterxml.jackson.annotation.JsonIgnore;
import edu.campus.navigator.domain.Enums.Role;
import jakarta.persistence.*;

/** A student, teacher or admin of an institution, or a personal (institution-free) account. Passwords are BCrypt hashes; nothing here is shared with third parties. */
@Entity
@Table(name = "app_user", uniqueConstraints = @UniqueConstraint(columnNames = {"institutionId", "email"}))
public class UserAccount extends BaseEntity {
    @Enumerated(EnumType.STRING) public Role role;
    public String name;
    public String email;
    @JsonIgnore public String passwordHash;
    public String department;
    /** Students: year of study and semester. */
    @Column(name = "study_year") public Integer year;
    public Integer semester;
    /** Student roll number or staff employee number. Only ever shown to its owner (masked) and to teachers of their courses. */
    public String memberNumber;
    public String title;          // teachers: "Dr.", "Prof." …
    public String officeLocation; // teachers
    public String avatarColor;
    /** Client preferences (theme, walking speed, accessibility…) as a JSON blob the app owns. */
    @Lob @JsonIgnore public String preferencesJson;
    /** Secret for the read-only calendar feed URL (.ics). */
    @JsonIgnore public String calendarToken;
    /** Bumped on password change / sign-out-everywhere; tokens carrying an older value are rejected. */
    @JsonIgnore public int tokenVersion;
    /** Authenticator-app secret (admins' 2-step sign-in); set when they start setting it up. */
    @JsonIgnore @Column(length = 64) public String totpSecret;
    @Column(columnDefinition = "boolean default false not null") public boolean totpEnabled;
    /** The last code's time step, so a code can't be used twice. */
    @JsonIgnore @Column(columnDefinition = "bigint default 0 not null") public long totpLastStep;
    /** Set when an admin created the account with a temporary password; cleared on the first password change. */
    @Column(columnDefinition = "boolean default false not null") public boolean mustChangePassword;
    /** False until the person enters the 6-digit code sent to their email. Accounts from before this existed count as verified. */
    @Column(columnDefinition = "boolean default true not null") public boolean emailVerified = true;
    @JsonIgnore public String emailCodeHash;
    @JsonIgnore public java.time.Instant emailCodeExpires;
    @JsonIgnore public java.time.Instant emailCodeSentAt;
    @JsonIgnore @Column(columnDefinition = "integer default 0 not null") public int emailCodeAttempts;
    /** Changes whenever the person uploads or removes their photo (0 = no photo), so apps refresh it. */
    @Column(columnDefinition = "bigint default 0 not null") public long photoVersion;
    /** When the person last used the app (to the minute). Shown to people they chat with as "last seen". */
    public java.time.Instant lastSeenAt;
}
