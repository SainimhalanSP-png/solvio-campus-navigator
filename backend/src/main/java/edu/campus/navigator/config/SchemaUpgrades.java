package edu.campus.navigator.config;

import java.sql.Connection;
import javax.sql.DataSource;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.CommandLineRunner;
import org.springframework.core.Ordered;
import org.springframework.core.annotation.Order;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;

/**
 * Small, idempotent fixes for databases created by an older version, run once at startup before anything
 * else touches the data. Hibernate's schema update adds new columns and tables but never changes an existing
 * column, so these cover what it can't.
 */
@Component
@Order(Ordered.HIGHEST_PRECEDENCE)
public class SchemaUpgrades implements CommandLineRunner {
    private static final Logger log = LoggerFactory.getLogger(SchemaUpgrades.class);
    private final DataSource dataSource;
    private final JdbcTemplate jdbc;

    public SchemaUpgrades(DataSource dataSource) {
        this.dataSource = dataSource;
        this.jdbc = new JdbcTemplate(dataSource);
    }

    @Override
    public void run(String... args) throws Exception {
        String product;
        try (Connection c = dataSource.getConnection()) {
            product = c.getMetaData().getDatabaseProductName().toLowerCase();
        }
        // The "personal" role was added later. Older schemas restrict app_user.role to the first three roles:
        // H2 as an ENUM column type, PostgreSQL as a CHECK constraint. Make it a plain string column.
        if (product.contains("h2")) {
            tryRun("ALTER TABLE app_user ALTER COLUMN role SET DATA TYPE VARCHAR(20)");
        } else if (product.contains("postgres")) {
            tryRun("ALTER TABLE app_user DROP CONSTRAINT IF EXISTS app_user_role_check");
        }
    }

    private void tryRun(String sql) {
        try {
            jdbc.execute(sql);
        } catch (Exception e) {
            log.debug("Schema upgrade skipped ({}): {}", sql, e.getMessage());
        }
    }
}
