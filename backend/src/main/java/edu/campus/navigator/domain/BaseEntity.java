package edu.campus.navigator.domain;

import jakarta.persistence.Column;
import jakarta.persistence.Id;
import jakarta.persistence.MappedSuperclass;
import jakarta.persistence.PrePersist;
import java.time.Instant;
import java.util.UUID;

/** String UUID id + creation time + owning institution, shared by almost every table. */
@MappedSuperclass
public abstract class BaseEntity {
    @Id @Column(length = 64) public String id;
    @Column(length = 64) public String institutionId;
    public Instant createdAt;

    @PrePersist
    void prePersist() {
        if (id == null) id = UUID.randomUUID().toString();
        if (createdAt == null) createdAt = Instant.now();
    }
}
