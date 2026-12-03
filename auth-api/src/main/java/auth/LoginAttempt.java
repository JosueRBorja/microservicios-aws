package auth;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.GeneratedValue;
import jakarta.persistence.GenerationType;
import jakarta.persistence.Id;
import jakarta.persistence.Table;

@Entity
@Table(name = "login_attempts")
public class LoginAttempt {
    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;

    @Column(nullable = false)
    private String username;

    @Column(name = "valid", nullable = false)
    private boolean valid;

    @Column(name = "created_at", nullable = false)
    private String createdAt;

    protected LoginAttempt() {}

    public LoginAttempt(String username, boolean valid, String createdAt) {
        this.username = username;
        this.valid = valid;
        this.createdAt = createdAt;
    }
}
