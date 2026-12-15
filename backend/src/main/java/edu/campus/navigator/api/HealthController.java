package edu.campus.navigator.api;

import edu.campus.navigator.util.Obj;
import java.time.Instant;
import java.time.format.DateTimeParseException;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.http.converter.HttpMessageNotReadableException;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.bind.annotation.RestControllerAdvice;
import org.springframework.web.method.annotation.MethodArgumentTypeMismatchException;
import org.springframework.web.server.ResponseStatusException;

@RestController
public class HealthController {
    @GetMapping("/api/v1/health")
    public Obj health() {
        return Obj.of().with("status", "ok").with("time", Instant.now().toString());
    }

    /** Every error leaves the API as {"error": "..."} with a sensible status, so the app can show the message. */
    @RestControllerAdvice
    public static class Errors {
        @ExceptionHandler(ResponseStatusException.class)
        public ResponseEntity<Obj> status(ResponseStatusException e) {
            return ResponseEntity.status(e.getStatusCode()).body(Obj.of().with("error", e.getReason()));
        }

        @ExceptionHandler({HttpMessageNotReadableException.class, MethodArgumentTypeMismatchException.class,
                DateTimeParseException.class, IllegalArgumentException.class})
        public ResponseEntity<Obj> badInput(Exception e) {
            return ResponseEntity.badRequest().body(Obj.of().with("error", "Some of the details aren't in the expected format."));
        }

        @ExceptionHandler(DataIntegrityViolationException.class)
        public ResponseEntity<Obj> conflict(Exception e) {
            return ResponseEntity.status(HttpStatus.CONFLICT).body(Obj.of().with("error", "That already exists."));
        }

        private static final org.slf4j.Logger log = org.slf4j.LoggerFactory.getLogger(Errors.class);

        /**
         * Anything else. Spring's own errors (unknown address, wrong method, a missing parameter) keep their
         * status; a real failure is logged here in full and the app gets a plain message, never a stack trace
         * or "Internal Server Error".
         */
        @ExceptionHandler(Exception.class)
        public ResponseEntity<Obj> unexpected(Exception e) {
            if (e instanceof org.springframework.web.ErrorResponse er) {
                int code = er.getStatusCode().value();
                String msg = code == 404 ? "Not found." : code == 405 ? "That action isn't supported here." : "Some of the details aren't in the expected format.";
                return ResponseEntity.status(er.getStatusCode()).body(Obj.of().with("error", msg));
            }
            log.error("Unexpected error", e);
            return ResponseEntity.status(HttpStatus.INTERNAL_SERVER_ERROR)
                    .body(Obj.of().with("error", "Something went wrong on the server. Please try again in a moment."));
        }
    }
}
