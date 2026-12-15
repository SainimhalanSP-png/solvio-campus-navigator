package edu.campus.navigator.domain;

import jakarta.persistence.*;

/** A phone that wants to be woken when something new arrives: a UnifiedPush endpoint or an Apple device token. */
@Entity
@Table(name = "push_device", indexes = {@Index(columnList = "userId"), @Index(columnList = "endpoint")})
public class PushDevice extends BaseEntity {
    @Column(length = 64) public String userId;
    /** "unifiedpush" or "apns". */
    @Column(length = 20) public String kind;
    /** UnifiedPush: the https URL to POST to. APNs: the device token. */
    @Column(length = 1000) public String endpoint;
    public java.time.Instant lastSeen;
}
