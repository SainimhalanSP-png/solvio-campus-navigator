package edu.campus.navigator.domain;

import jakarta.persistence.*;
import java.time.Instant;

/** A person's own profile photo, kept apart from the account so it's only loaded when someone views it. */
@Entity
@Table(name = "user_photo")
public class UserPhoto {
    @Id @Column(length = 64) public String userId;
    @Lob @Basic(fetch = FetchType.LAZY) public byte[] bytes;
    @Column(length = 40) public String type;
    public Instant updatedAt;
}
