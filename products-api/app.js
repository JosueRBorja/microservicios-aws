const express = require("express");
const fs = require("fs");
const path = require("path");
const { DataTypes, Sequelize } = require("sequelize");

const app = express();
const dbPath = process.env.DB_PATH || "/data/products.db";
const postgres = process.env.DB_ENGINE === "postgres";
if (!postgres) fs.mkdirSync(path.dirname(dbPath), { recursive: true });
const sequelize = postgres
  ? new Sequelize(process.env.DB_NAME, process.env.DB_USER, process.env.DB_PASSWORD, {
      dialect: "postgres",
      host: process.env.DB_HOST,
      dialectOptions: { ssl: { rejectUnauthorized: false } },
      logging: false,
    })
  : new Sequelize({ dialect: "sqlite", storage: dbPath, logging: false });

const Product = sequelize.define("Product", {
  id: { type: DataTypes.INTEGER, primaryKey: true, autoIncrement: true },
  name: { type: DataTypes.STRING, allowNull: false },
  description: { type: DataTypes.TEXT, allowNull: false, defaultValue: "" },
  price: { type: DataTypes.FLOAT, allowNull: false },
  stock: { type: DataTypes.INTEGER, allowNull: false, defaultValue: 0 },
}, {
  tableName: "products",
  timestamps: false,
});

app.use(express.json());

app.get("/health", (_req, res) => res.json({ estado: "activo", servicio: "productos" }));
app.get("/products", async (_req, res, next) => {
  try {
    const products = await Product.findAll({ order: [["id", "ASC"]] });
    return res.json(products);
  } catch (error) {
    return next(error);
  }
});
app.post("/products", async (req, res, next) => {
  const { name, description = "", price, stock = 0 } = req.body || {};
  if (!name || !Number.isFinite(price) || price < 0 || !Number.isInteger(stock) || stock < 0) {
    return res.status(400).json({ error: "El nombre, el precio y el stock deben ser válidos" });
  }
  try {
    const product = await Product.create({ name, description, price, stock });
    return res.status(201).json(product);
  } catch (error) {
    return next(error);
  }
});
app.get("/products/:id", async (req, res, next) => {
  const id = Number(req.params.id);
  if (!Number.isInteger(id) || id < 1) {
    return res.status(400).json({ error: "El identificador no es válido" });
  }
  try {
    const product = await Product.findByPk(id);
    return product ? res.json(product) : res.status(404).json({ error: "Producto no encontrado" });
  } catch (error) {
    return next(error);
  }
});
app.put("/products/:id", async (req, res, next) => {
  const id = Number(req.params.id);
  if (!Number.isInteger(id) || id < 1) {
    return res.status(400).json({ error: "El identificador no es válido" });
  }
  try {
    const product = await Product.findByPk(id);
    if (!product) return res.status(404).json({ error: "Producto no encontrado" });
    const { name = product.name, description = product.description, price = product.price,
      stock = product.stock } = req.body || {};
    if (!name || !Number.isFinite(price) || price < 0 || !Number.isInteger(stock) || stock < 0) {
      return res.status(400).json({ error: "El nombre, el precio y el stock deben ser válidos" });
    }
    await product.update({ name, description, price, stock });
    return res.json(product);
  } catch (error) {
    return next(error);
  }
});
app.delete("/products/:id", async (req, res, next) => {
  const id = Number(req.params.id);
  if (!Number.isInteger(id) || id < 1) {
    return res.status(400).json({ error: "El identificador no es válido" });
  }
  try {
    const deleted = await Product.destroy({ where: { id } });
    return deleted ? res.json({ message: "Producto eliminado" })
      : res.status(404).json({ error: "Producto no encontrado" });
  } catch (error) {
    return next(error);
  }
});

app.use((error, _req, res, _next) => {
  console.error(error);
  const badRequest = error.status === 400;
  return res.status(badRequest ? 400 : 500).json({
    error: badRequest ? "La solicitud debe contener JSON válido" : "Ocurrió un error interno",
  });
});

async function start() {
  await sequelize.authenticate();
  await sequelize.sync();
  app.listen(8003, "0.0.0.0", () => console.log("API de productos activa en el puerto 8003"));
}

start().catch((error) => {
  console.error("No se pudo iniciar la API de productos", error);
  process.exitCode = 1;
});
