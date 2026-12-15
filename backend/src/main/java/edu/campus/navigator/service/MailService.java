package edu.campus.navigator.service;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.time.ZonedDateTime;
import java.time.format.DateTimeFormatter;
import java.util.Base64;
import java.util.UUID;
import javax.net.ssl.SSLParameters;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.SSLSocketFactory;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.web.server.ResponseStatusException;

/**
 * Sends plain-text email straight to the SMTP server this Solvio server is configured with (campus.mail.*,
 * set via the SOLVIO_MAIL_* environment variables), over TLS: port 465 directly, any other port with
 * STARTTLS. No third-party email API and no extra library. The "demo" test profile writes messages to the
 * server log instead, so automated checks run without a mailbox.
 */
@Service
public class MailService {
    private static final Logger log = LoggerFactory.getLogger(MailService.class);

    private final String host, username, password, from;
    private final int port;
    private final boolean devLog;

    public MailService(@Value("${campus.mail.host:}") String host, @Value("${campus.mail.port:587}") int port,
                       @Value("${campus.mail.username:}") String username, @Value("${campus.mail.password:}") String password,
                       @Value("${campus.mail.from:}") String from, @Value("${campus.mail.dev-log:false}") boolean devLog) {
        this.host = host == null ? "" : host.trim();
        this.port = port;
        this.username = username == null ? "" : username.trim();
        this.password = password == null ? "" : password;
        this.from = from == null || from.isBlank() ? this.username : from.trim();
        this.devLog = devLog;
        if (this.host.isEmpty() && !devLog) {
            log.warn("Email isn't set up (SOLVIO_MAIL_HOST is empty): new accounts can't receive their verification code.");
        }
    }

    public void send(String to, String subject, String text) {
        if (to.contains("\r") || to.contains("\n") || subject.contains("\r") || subject.contains("\n")) throw new IllegalArgumentException("bad header");
        if (host.isEmpty()) {
            if (devLog) {
                log.info("[test mailbox] to={} subject=\"{}\"\n{}", to, subject, text);
                return;
            }
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,
                    "This server can't send email yet, so new accounts can't be verified. Ask its administrator to set up email.");
        }
        try {
            deliver(to, subject, text);
        } catch (IOException | RuntimeException e) {
            log.warn("Couldn't send email: {}", e.getMessage());
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE, "Couldn't send the email just now. Please try again in a minute.");
        }
    }

    private void deliver(String to, String subject, String text) throws IOException {
        SSLSocketFactory tls = (SSLSocketFactory) SSLSocketFactory.getDefault();
        Socket socket;
        if (port == 465) {
            socket = secure(tls.createSocket(), true);
        } else {
            socket = new Socket();
            socket.connect(new InetSocketAddress(host, port), 10_000);
        }
        socket.setSoTimeout(15_000);
        try (Socket s0 = socket) {
            Conn c = new Conn(socket);
            c.expect(220);
            c.cmd("EHLO solvio", 250);
            if (port != 465) {
                c.cmd("STARTTLS", 220);
                SSLSocket upgraded = (SSLSocket) tls.createSocket(socket, host, port, true);
                verifyHost(upgraded);
                upgraded.startHandshake();
                c = new Conn(upgraded);
                c.cmd("EHLO solvio", 250);
            }
            if (!username.isEmpty()) {
                c.cmd("AUTH LOGIN", 334);
                c.cmd(b64(username), 334);
                c.cmd(b64(password), 235);
            }
            c.cmd("MAIL FROM:<" + from + ">", 250);
            c.cmd("RCPT TO:<" + to + ">", 250, 251);
            c.cmd("DATA", 354);
            StringBuilder m = new StringBuilder();
            m.append("From: Solvio <").append(from).append(">\r\n");
            m.append("To: <").append(to).append(">\r\n");
            m.append("Subject: =?UTF-8?B?").append(b64(subject)).append("?=\r\n");
            m.append("Date: ").append(DateTimeFormatter.RFC_1123_DATE_TIME.format(ZonedDateTime.now())).append("\r\n");
            m.append("Message-ID: <").append(UUID.randomUUID()).append("@solvio>\r\n");
            m.append("MIME-Version: 1.0\r\nContent-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n");
            String body = b64(text.replace("\r\n", "\n").replace("\n", "\r\n"));
            for (int i = 0; i < body.length(); i += 76) m.append(body, i, Math.min(body.length(), i + 76)).append("\r\n");
            m.append(".");
            c.cmd(m.toString(), 250);
            c.cmd("QUIT", 221);
        }
    }

    private Socket secure(Socket raw, boolean connect) throws IOException {
        SSLSocket s = (SSLSocket) raw;
        verifyHost(s);
        if (connect) s.connect(new InetSocketAddress(host, port), 10_000);
        s.startHandshake();
        return s;
    }

    /** The certificate must be for this host name, not just any valid certificate. */
    private static void verifyHost(SSLSocket s) {
        SSLParameters p = s.getSSLParameters();
        p.setEndpointIdentificationAlgorithm("HTTPS");
        s.setSSLParameters(p);
    }

    private static String b64(String s) {
        return Base64.getEncoder().encodeToString(s.getBytes(StandardCharsets.UTF_8));
    }

    private static final class Conn {
        final BufferedReader in;
        final OutputStream out;

        Conn(Socket s) throws IOException {
            in = new BufferedReader(new InputStreamReader(s.getInputStream(), StandardCharsets.UTF_8));
            out = s.getOutputStream();
        }

        void cmd(String line, int... ok) throws IOException {
            out.write((line + "\r\n").getBytes(StandardCharsets.UTF_8));
            out.flush();
            expect(ok);
        }

        void expect(int... ok) throws IOException {
            String line;
            do {
                line = in.readLine();
                if (line == null) throw new IOException("mail server closed the connection");
            } while (line.length() > 3 && line.charAt(3) == '-');
            int code;
            try {
                code = Integer.parseInt(line.substring(0, 3));
            } catch (RuntimeException e) {
                throw new IOException("unexpected reply from mail server");
            }
            for (int k : ok) if (k == code) return;
            // Never echo credentials: only the status code goes to the log.
            throw new IOException("mail server replied " + code);
        }
    }
}
