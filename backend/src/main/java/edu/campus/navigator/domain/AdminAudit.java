package edu.campus.navigator.domain;

import jakarta.persistence.*;

/** One change made in the admin area: who, what, when and from where. Kept so admins can review them. */
@Entity
@Table(name = "admin_audit", indexes = @Index(columnList = "institutionId,createdAt"))
public class AdminAudit extends BaseEntity {
    @Column(length = 64) public String userId;
    public String userName;
    @Column(length = 10) public String method;
    @Column(length = 300) public String path;
    public int status;
    @Column(length = 64) public String ip;
}
