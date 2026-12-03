package auth;

import com.google.gson.Gson;
import com.google.gson.JsonObject;
import jakarta.persistence.EntityManager;
import jakarta.persistence.EntityManagerFactory;
import jakarta.persistence.EntityTransaction;
import jakarta.persistence.Persistence;
import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;
import java.io.IOException;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Instant;
import java.util.Map;
import java.util.HashMap;
import java.util.logging.Level;
import java.util.logging.Logger;

public class AuthApi {
    private static final Gson gson = new Gson();
    private static final String dbPath = System.getenv().getOrDefault("DB_PATH", "/data/auth.db");
    private static final Logger logger = Logger.getLogger(AuthApi.class.getName());
    private static EntityManagerFactory entityManagerFactory;

    private static void respond(HttpExchange exchange, int status, Object body) throws IOException {
        byte[] bytes = gson.toJson(body).getBytes(StandardCharsets.UTF_8);
        exchange.getResponseHeaders().set("Content-Type", "application/json; charset=utf-8");
        exchange.sendResponseHeaders(status, bytes.length);
        exchange.getResponseBody().write(bytes);
        exchange.close();
    }

    private static void seedCredential() {
        EntityManager manager = entityManagerFactory.createEntityManager();
        EntityTransaction transaction = manager.getTransaction();
        try {
            transaction.begin();
            if (manager.find(Credential.class, "admin") == null) {
                manager.persist(new Credential("admin", "admin123"));
            }
            transaction.commit();
        } catch (RuntimeException exception) {
            if (transaction.isActive()) {
                transaction.rollback();
            }
            throw exception;
        } finally {
            manager.close();
        }
    }

    private static JsonObject jsonBody(HttpExchange exchange) throws IOException {
        return gson.fromJson(new String(exchange.getRequestBody().readAllBytes(),
            StandardCharsets.UTF_8), JsonObject.class);
    }

    private static String requiredString(JsonObject body, String field) {
        if (body == null || !body.has(field) || !body.get(field).isJsonPrimitive()
            || !body.getAsJsonPrimitive(field).isString() || body.get(field).getAsString().isBlank()) {
            throw new IllegalArgumentException("Campo obligatorio: " + field);
        }
        return body.get(field).getAsString();
    }

    private static void credentials(HttpExchange exchange, String path) throws IOException {
        String method = exchange.getRequestMethod();
        boolean collection = path.equals("/credentials");
        String username = collection ? null : path.substring("/credentials/".length());
        String password = null;
        try {
            if (collection && method.equals("POST")) {
                JsonObject body = jsonBody(exchange);
                username = requiredString(body, "username");
                if (!username.matches("[A-Za-z0-9_.-]{1,64}")) {
                    throw new IllegalArgumentException("Usuario inválido");
                }
                password = requiredString(body, "password");
            } else if (!collection && method.equals("PUT")) {
                password = requiredString(jsonBody(exchange), "password");
            }
        } catch (RuntimeException exception) {
            respond(exchange, 400, Map.of("error", "Usuario o contraseña inválidos"));
            return;
        }
        EntityManager manager = entityManagerFactory.createEntityManager();
        EntityTransaction transaction = manager.getTransaction();
        try {
            if (collection && method.equals("GET")) {
                var names = manager.createQuery("select c.username from Credential c order by c.username",
                    String.class).getResultList();
                respond(exchange, 200, names.stream().map(name -> Map.of("username", name)).toList());
                return;
            }
            if (username == null || !username.matches("[A-Za-z0-9_.-]{1,64}")) {
                respond(exchange, 404, Map.of("error", "Ruta no encontrada"));
                return;
            }
            transaction.begin();
            Credential credential = manager.find(Credential.class, username);
            if (collection && method.equals("POST")) {
                if (credential != null) {
                    respond(exchange, 409, Map.of("error", "El usuario ya existe"));
                    return;
                }
                manager.persist(new Credential(username, password));
                transaction.commit();
                respond(exchange, 201, Map.of("username", username));
                return;
            }
            if (credential == null) {
                respond(exchange, 404, Map.of("error", "Usuario no encontrado"));
                return;
            }
            switch (method) {
                case "GET" -> respond(exchange, 200, Map.of("username", username));
                case "PUT" -> {
                    credential.setPassword(password);
                    transaction.commit();
                    respond(exchange, 200, Map.of("username", username));
                }
                case "DELETE" -> {
                    manager.remove(credential);
                    transaction.commit();
                    respond(exchange, 200, Map.of("message", "Credencial eliminada"));
                }
                default -> respond(exchange, 405, Map.of("error", "Método no permitido"));
            }
        } catch (RuntimeException exception) {
            logger.log(Level.SEVERE, "No se pudo procesar la credencial", exception);
            respond(exchange, 500, Map.of("error", "Ocurrió un error interno"));
        } finally {
            if (transaction.isActive()) transaction.rollback();
            manager.close();
        }
    }

    private static void handle(HttpExchange exchange) throws IOException {
        String path = exchange.getRequestURI().getPath();
        if (path.equals("/health") && exchange.getRequestMethod().equals("GET")) {
            respond(exchange, 200, Map.of("estado", "activo", "servicio", "autenticación"));
            return;
        }
        if (path.equals("/credentials") || path.startsWith("/credentials/")) {
            credentials(exchange, path);
            return;
        }
        if (!path.equals("/login") || !exchange.getRequestMethod().equals("POST")) {
            respond(exchange, 404, Map.of("error", "Ruta no encontrada"));
            return;
        }

        JsonObject input;
        String username;
        String password;
        try {
            input = gson.fromJson(
                new String(exchange.getRequestBody().readAllBytes(), StandardCharsets.UTF_8), JsonObject.class);
            if (input == null || !input.has("username") || !input.has("password")) {
                respond(exchange, 400, Map.of("error", "El usuario y la contraseña son obligatorios"));
                return;
            }
            username = input.get("username").getAsString();
            password = input.get("password").getAsString();
        } catch (RuntimeException exception) {
            respond(exchange, 400, Map.of("error", "La solicitud debe contener JSON válido"));
            return;
        }

        EntityManager manager = entityManagerFactory.createEntityManager();
        EntityTransaction transaction = manager.getTransaction();
        try {
            transaction.begin();
            Credential credential = manager.find(Credential.class, username);
            boolean valid = credential != null && credential.matches(password);
            manager.persist(new LoginAttempt(username, valid, Instant.now().toString()));
            transaction.commit();
            respond(exchange, 200, Map.of(
                "valid", valid, "message", valid ? "Credenciales válidas" : "Credenciales inválidas"));
        } catch (RuntimeException exception) {
            if (transaction.isActive()) {
                transaction.rollback();
            }
            logger.log(Level.SEVERE, "No se pudo procesar el login", exception);
            respond(exchange, 500, Map.of("error", "Ocurrió un error al validar las credenciales"));
        } finally {
            manager.close();
        }
    }

    public static void main(String[] args) throws Exception {
        Map<String, String> properties = new HashMap<>();
        if ("postgres".equals(System.getenv("DB_ENGINE"))) {
            properties.put("jakarta.persistence.jdbc.url", "jdbc:postgresql://"
                + System.getenv("DB_HOST") + ":5432/" + System.getenv("DB_NAME") + "?sslmode=require");
            properties.put("jakarta.persistence.jdbc.driver", "org.postgresql.Driver");
            properties.put("jakarta.persistence.jdbc.user", System.getenv("DB_USER"));
            properties.put("jakarta.persistence.jdbc.password", System.getenv("DB_PASSWORD"));
            properties.put("hibernate.dialect", "org.hibernate.dialect.PostgreSQLDialect");
        } else {
            Path parent = Path.of(dbPath).getParent();
            if (parent != null) {
                Files.createDirectories(parent);
            }
            properties.put("jakarta.persistence.jdbc.url", "jdbc:sqlite:" + dbPath);
        }
        entityManagerFactory = Persistence.createEntityManagerFactory("auth-unit", properties);
        if (!"postgres".equals(System.getenv("DB_ENGINE"))) {
            seedCredential();
        }
        HttpServer server = HttpServer.create(new InetSocketAddress("0.0.0.0", 8001), 0);
        server.createContext("/", AuthApi::handle);
        server.start();
        logger.info("API de autenticación activa en el puerto 8001");
    }
}
