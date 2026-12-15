package edu.campus.navigator.api;

import edu.campus.navigator.domain.UserAccount;
import edu.campus.navigator.repo.Repositories.UserRepo;
import edu.campus.navigator.service.AcademicService;
import edu.campus.navigator.util.Http;
import edu.campus.navigator.util.Obj;
import java.nio.charset.StandardCharsets;
import java.time.*;
import java.time.format.DateTimeFormatter;
import java.util.List;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

/**
 * Read-only iCalendar feed so classes, deadlines and events show up in Google/Apple/Outlook calendars.
 * The URL contains a per-user secret instead of a session token; regenerating it is part of deleting the
 * account / signing out everywhere.
 */
@RestController
public class CalendarFeedController {
    private static final DateTimeFormatter ICS = DateTimeFormatter.ofPattern("yyyyMMdd'T'HHmmss'Z'");
    private final UserRepo users;
    private final MeController me;
    private final AcademicService academics;

    public CalendarFeedController(UserRepo users, MeController me, AcademicService academics) {
        this.users = users; this.me = me; this.academics = academics;
    }

    @GetMapping("/api/v1/calendar/{token}.ics")
    public ResponseEntity<byte[]> feed(@PathVariable String token) {
        UserAccount u = users.findByCalendarToken(token)
                .orElseThrow(() -> Http.notFound("Calendar"));
        ZoneId zone = academics.zone(academics.institution(u.institutionId));
        LocalDate today = LocalDate.now(zone);
        List<Obj> items = me.calendarItems(u, today.minusDays(7), today.plusDays(60));
        StringBuilder sb = new StringBuilder();
        sb.append("BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Solvio//EN\r\nCALSCALE:GREGORIAN\r\nX-WR-CALNAME:Solvio — ")
                .append(escape(u.name)).append("\r\n");
        int i = 0;
        for (Obj o : items) {
            LocalDateTime start = LocalDateTime.parse((String) o.get("start"));
            LocalDateTime end = o.get("end") != null ? LocalDateTime.parse((String) o.get("end")) : start.plusMinutes(30);
            sb.append("BEGIN:VEVENT\r\n")
                    .append("UID:").append(u.id).append('-').append(i++).append('-').append(start.toLocalDate()).append("@solvio\r\n")
                    .append("DTSTAMP:").append(ICS.format(Instant.now().atZone(ZoneOffset.UTC))).append("\r\n")
                    .append("DTSTART:").append(ICS.format(start.atZone(zone).withZoneSameInstant(ZoneOffset.UTC))).append("\r\n")
                    .append("DTEND:").append(ICS.format(end.atZone(zone).withZoneSameInstant(ZoneOffset.UTC))).append("\r\n")
                    .append("SUMMARY:").append(escape(String.valueOf(o.get("title")))).append("\r\n");
            if (o.get("location") != null) sb.append("LOCATION:").append(escape(String.valueOf(o.get("location")))).append("\r\n");
            sb.append("CATEGORIES:").append(o.get("kind")).append("\r\nEND:VEVENT\r\n");
        }
        sb.append("END:VCALENDAR\r\n");
        return ResponseEntity.ok().contentType(MediaType.parseMediaType("text/calendar; charset=utf-8"))
                .body(sb.toString().getBytes(StandardCharsets.UTF_8));
    }

    private static String escape(String s) {
        return s.replace("\\", "\\\\").replace(",", "\\,").replace(";", "\\;").replace("\n", "\\n");
    }
}
