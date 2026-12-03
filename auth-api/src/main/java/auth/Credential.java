package auth;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.Table;
import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.Base64;
import javax.crypto.SecretKeyFactory;
import javax.crypto.spec.PBEKeySpec;

@Entity
@Table(name = "credentials")
public class Credential {
    @Id
    @Column(nullable = false)
    private String username;

    @Column(nullable = false)
    private String password;

    protected Credential() {}

    public Credential(String username, String password) {
        this.username = username;
        setPassword(password);
    }

    public void setPassword(String value) {
        byte[] salt = new byte[16];
        new SecureRandom().nextBytes(salt);
        password = "pbkdf2$" + Base64.getEncoder().encodeToString(salt)
            + "$" + Base64.getEncoder().encodeToString(derive(value, salt));
    }

    public boolean matches(String value) {
        if (!password.startsWith("pbkdf2$")) {
            return password.equals(value); // Credenciales SQLite de la actividad anterior.
        }
        String[] parts = password.split("[$]");
        byte[] salt = Base64.getDecoder().decode(parts[1]);
        return MessageDigest.isEqual(Base64.getDecoder().decode(parts[2]), derive(value, salt));
    }

    private static byte[] derive(String value, byte[] salt) {
        PBEKeySpec spec = new PBEKeySpec(value.toCharArray(), salt, 600_000, 256);
        try {
            return SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).getEncoded();
        } catch (GeneralSecurityException exception) {
            throw new IllegalStateException("No se pudo procesar la contraseña", exception);
        } finally {
            spec.clearPassword();
        }
    }
}
