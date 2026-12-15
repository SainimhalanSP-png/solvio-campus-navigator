package edu.campus.navigator;

import java.nio.file.Files;
import java.nio.file.Path;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.data.jpa.repository.config.EnableJpaRepositories;
import org.springframework.scheduling.annotation.EnableScheduling;

@SpringBootApplication
@EnableScheduling
@EnableJpaRepositories(considerNestedRepositories = true)
public class CampusApplication {
    public static void main(String[] args) {
        avoidLongSocketPathOnWindows();
        SpringApplication.run(CampusApplication.class, args);
    }

    /**
     * On Windows, Java's NIO selector creates a small Unix-domain socket in the temp folder. When that
     * folder's path is long or uses a short 8.3 name such as "SAMPLE~1", the server fails with
     * "Unable to establish loopback connection". Use a short, shared folder instead unless one is set.
     */
    private static void avoidLongSocketPathOnWindows() {
        if (!System.getProperty("os.name", "").toLowerCase().contains("win")) return;
        if (System.getProperty("jdk.net.unixdomain.tmpdir") != null) return;
        try {
            Path dir = Path.of(System.getenv().getOrDefault("PUBLIC", "C:\\Users\\Public"), "solvio-tmp");
            Files.createDirectories(dir);
            System.setProperty("jdk.net.unixdomain.tmpdir", dir.toString());
        } catch (Exception ignored) {
            // Fall back to the JVM default.
        }
    }
}
