import hashlib
import os
from pathlib import Path

from flask import Flask, jsonify, request
from flask_sqlalchemy import SQLAlchemy
from sqlalchemy.exc import IntegrityError
from sqlalchemy.engine import URL

app = Flask(__name__)
DB_PATH = os.environ.get("DB_PATH", "/data/users.db")
if os.environ.get("DB_ENGINE", "sqlite") == "postgres":
    app.config["SQLALCHEMY_DATABASE_URI"] = URL.create(
        "postgresql+psycopg", username=os.environ["DB_USER"], password=os.environ["DB_PASSWORD"],
        host=os.environ["DB_HOST"], port=5432, database=os.environ["DB_NAME"],
        query={"sslmode": "require"},
    )
else:
    Path(DB_PATH).parent.mkdir(parents=True, exist_ok=True)
    app.config["SQLALCHEMY_DATABASE_URI"] = f"sqlite:///{DB_PATH}"
app.config["SQLALCHEMY_TRACK_MODIFICATIONS"] = False
db = SQLAlchemy(app)


class User(db.Model):
    __tablename__ = "users"

    id = db.Column(db.Integer, primary_key=True)
    name = db.Column(db.String, nullable=False)
    email = db.Column(db.String, nullable=False, unique=True)
    password_hash = db.Column(db.String, nullable=False)


with app.app_context():
    db.create_all()


def public_user(user):
    return {"id": user.id, "name": user.name, "email": user.email}


@app.get("/health")
def health():
    return jsonify({"estado": "activo", "servicio": "usuarios"})


@app.route("/users", methods=["GET", "POST"])
def users():
    if request.method == "GET":
        rows = User.query.order_by(User.id).all()
        return jsonify([public_user(user) for user in rows])

    data = request.get_json(silent=True) or {}
    if not all(data.get(key) for key in ("name", "email", "password")):
        return jsonify({"error": "El nombre, el correo y la contraseña son obligatorios"}), 400
    user = User(
        name=data["name"],
        email=data["email"],
        password_hash=hashlib.sha256(data["password"].encode()).hexdigest(),
    )
    db.session.add(user)
    try:
        db.session.commit()
    except IntegrityError:
        db.session.rollback()
        return jsonify({"error": "El correo ya está registrado"}), 409
    return jsonify(public_user(user)), 201


@app.route("/users/<int:user_id>", methods=["GET", "PUT", "DELETE"])
def user(user_id):
    current = db.session.get(User, user_id)
    if current is None:
        return jsonify({"error": "Usuario no encontrado"}), 404
    if request.method == "GET":
        return jsonify(public_user(current))
    if request.method == "DELETE":
        db.session.delete(current)
        db.session.commit()
        return jsonify({"message": "Usuario eliminado"})

    data = request.get_json(silent=True) or {}
    current.name = data.get("name", current.name)
    current.email = data.get("email", current.email)
    if data.get("password"):
        current.password_hash = hashlib.sha256(data["password"].encode()).hexdigest()
    try:
        db.session.commit()
    except IntegrityError:
        db.session.rollback()
        return jsonify({"error": "El correo ya está registrado"}), 409
    return jsonify(public_user(current))


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8000)
