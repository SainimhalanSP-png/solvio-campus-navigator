package edu.campus.navigator.config;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import edu.campus.navigator.domain.Institution;
import edu.campus.navigator.repo.Repositories.InstitutionRepo;
import java.io.InputStream;
import java.sql.Timestamp;
import java.time.Instant;
import java.util.*;
import java.util.zip.GZIPInputStream;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.CommandLineRunner;
import org.springframework.core.annotation.Order;
import org.springframework.core.io.ClassPathResource;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;

/**
 * Loads the catalogue of real universities and colleges (built from open data by
 * scripts/import_universities.py and shipped inside the server) into this server's own database.
 * Runs once per catalogue version and only adds institutions that aren't there yet, so institutions
 * already set up on Solvio are never touched. After this, the app needs nothing from outside.
 */
@Component
@Order(1)
public class CatalogLoader implements CommandLineRunner {
    private static final Logger log = LoggerFactory.getLogger(CatalogLoader.class);
    private static final String RESOURCE = "catalog/institutions.json.gz";

    private final JdbcTemplate jdbc;
    private final InstitutionRepo institutions;
    private final ObjectMapper json;
    private final boolean enabled;

    public CatalogLoader(JdbcTemplate jdbc, InstitutionRepo institutions, ObjectMapper json,
                         @Value("${campus.catalog.enabled:true}") boolean enabled) {
        this.jdbc = jdbc; this.institutions = institutions; this.json = json; this.enabled = enabled;
    }

    @Override
    public void run(String... args) throws Exception {
        ClassPathResource res = new ClassPathResource(RESOURCE);
        if (!enabled || !res.exists()) return;
        jdbc.execute("CREATE TABLE IF NOT EXISTS app_meta (k VARCHAR(64) PRIMARY KEY, v VARCHAR(200))");

        JsonNode root;
        try (InputStream in = new GZIPInputStream(res.getInputStream())) {
            root = json.readTree(in);
        }
        String version = root.path("version").asText("");
        List<String> loaded = jdbc.queryForList("SELECT v FROM app_meta WHERE k = 'catalog_version'", String.class);
        if (!loaded.isEmpty() && loaded.get(0).equals(version)) return;

        Set<String> ids = new HashSet<>(institutions.catalogIds());
        Set<String> names = new HashSet<>(institutions.nameKeys());
        List<Object[]> rows = new ArrayList<>();
        List<Object[]> refresh = new ArrayList<>();
        Timestamp now = Timestamp.from(Instant.now());
        for (JsonNode n : root.path("institutions")) {
            String name = clip(n.path("name").asText(""), 250);
            String country = clip(n.path("country").asText(""), 80);
            String qid = n.path("wikidata").asText(null);
            if (name.isEmpty()) continue;
            List<String> domains = new ArrayList<>();
            n.path("domains").forEach(d -> domains.add(d.asText().toLowerCase(Locale.ROOT)));
            String domainList = domains.isEmpty() ? null : clip(String.join(",", domains), 300);
            if (qid != null && ids.contains(qid)) {
                // Already listed: refresh the public facts, but only while nobody has set it up on Solvio.
                refresh.add(new Object[]{name, country, clip(n.path("region").asText(""), 80), clip(n.path("website").asText(null), 300),
                        n.has("lat") ? n.get("lat").asDouble() : null, n.has("lng") ? n.get("lng").asDouble() : null, domainList, qid});
                continue;
            }
            if (!names.add(country.toLowerCase(Locale.ROOT) + "|" + name.toLowerCase(Locale.ROOT))) continue;
            rows.add(new Object[]{
                    UUID.randomUUID().toString(), name, country, clip(n.path("region").asText(""), 80), clip(n.path("iso2").asText(null), 2),
                    qid, clip(n.path("website").asText(null), 300),
                    n.has("lat") ? n.get("lat").asDouble() : null, n.has("lng") ? n.get("lng").asDouble() : null,
                    domainList, "email", false, false, "UTC", 75.0, Institution.DEFAULT_SCALE, 10.0, 160.0,
                    -10.0, -10.0, 150.0, 80.0, true, now});
        }
        if (!rows.isEmpty()) {
            log.info("Adding {} real institutions from the catalogue ({})…", rows.size(), version);
            String sql = "INSERT INTO institution (id, name, country, region, iso2, wikidata_id, website, latitude, longitude, "
                    + "email_domains, login_with, on_quad, personal_space, timezone, attendance_target, grade_scale, max_grade_points, "
                    + "degree_credits, bounds_minx, bounds_miny, bounds_maxx, bounds_maxy, open_student_signup, created_at) "
                    + "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)";
            for (int i = 0; i < rows.size(); i += 2000) {
                jdbc.batchUpdate(sql, rows.subList(i, Math.min(rows.size(), i + 2000)));
            }
        }
        if (!refresh.isEmpty()) {
            String sql = "UPDATE institution SET name = ?, country = ?, region = ?, website = ?, latitude = ?, longitude = ?, email_domains = ? "
                    + "WHERE wikidata_id = ? AND on_quad = FALSE";
            for (int i = 0; i < refresh.size(); i += 2000) {
                jdbc.batchUpdate(sql, refresh.subList(i, Math.min(refresh.size(), i + 2000)));
            }
            log.info("Refreshed {} listed institutions.", refresh.size());
        }
        jdbc.update("DELETE FROM app_meta WHERE k = 'catalog_version'");
        jdbc.update("INSERT INTO app_meta (k, v) VALUES ('catalog_version', ?)", version);
        log.info("Institution catalogue {} is loaded.", version);
    }

    private static String clip(String s, int max) {
        if (s == null) return null;
        s = s.trim();
        return s.length() > max ? s.substring(0, max) : s;
    }
}
