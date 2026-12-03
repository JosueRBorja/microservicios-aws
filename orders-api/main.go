package main

import (
	"encoding/json"
	"errors"
	"log"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/glebarez/sqlite"
	"gorm.io/driver/postgres"
	"gorm.io/gorm"
)

type Order struct {
	ID        uint   `json:"id" gorm:"primaryKey"`
	Item      string `json:"item" gorm:"not null"`
	Quantity  int    `json:"quantity" gorm:"not null"`
	Status    string `json:"status" gorm:"not null"`
	CreatedAt string `json:"created_at" gorm:"not null"`
}

var db *gorm.DB

func writeJSON(w http.ResponseWriter, status int, value any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(value)
}

func readOrder(r *http.Request) (Order, error) {
	var order Order
	err := json.NewDecoder(r.Body).Decode(&order)
	return order, err
}

func findOrder(id uint) (Order, error) {
	var order Order
	err := db.First(&order, id).Error
	return order, err
}

func ordersHandler(w http.ResponseWriter, r *http.Request) {
	if r.URL.Path == "/health" && r.Method == http.MethodGet {
		writeJSON(w, http.StatusOK, map[string]string{"estado": "activo", "servicio": "pedidos"})
		return
	}
	if r.URL.Path == "/orders" {
		switch r.Method {
		case http.MethodGet:
			var orders []Order
			if err := db.Order("id ASC").Find(&orders).Error; err != nil {
				writeJSON(w, 500, map[string]string{"error": err.Error()})
				return
			}
			writeJSON(w, 200, orders)
		case http.MethodPost:
			order, err := readOrder(r)
			if err != nil || strings.TrimSpace(order.Item) == "" || order.Quantity < 1 {
				writeJSON(w, 400, map[string]string{"error": "El producto y la cantidad deben ser válidos"})
				return
			}
			if order.Status == "" {
				order.Status = "pendiente"
			}
			order.CreatedAt = time.Now().UTC().Format(time.RFC3339)
			if err := db.Create(&order).Error; err != nil {
				writeJSON(w, 500, map[string]string{"error": err.Error()})
				return
			}
			writeJSON(w, 201, order)
		default:
			writeJSON(w, 405, map[string]string{"error": "Método no permitido"})
		}
		return
	}

	parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/")
	if len(parts) < 2 || parts[0] != "orders" {
		writeJSON(w, 404, map[string]string{"error": "Ruta no encontrada"})
		return
	}
	id, err := strconv.Atoi(parts[1])
	if err != nil || id < 1 {
		writeJSON(w, 400, map[string]string{"error": "El identificador no es válido"})
		return
	}
	order, err := findOrder(uint(id))
	if errors.Is(err, gorm.ErrRecordNotFound) {
		writeJSON(w, 404, map[string]string{"error": "Pedido no encontrado"})
		return
	}
	if err != nil {
		writeJSON(w, 500, map[string]string{"error": err.Error()})
		return
	}
	if len(parts) == 3 && parts[2] == "status" && r.Method == http.MethodPatch {
		var input struct {
			Status string `json:"status"`
		}
		if json.NewDecoder(r.Body).Decode(&input) != nil || strings.TrimSpace(input.Status) == "" {
			writeJSON(w, 400, map[string]string{"error": "El estado es obligatorio"})
			return
		}
		if err := db.Model(&order).Update("status", input.Status).Error; err != nil {
			writeJSON(w, 500, map[string]string{"error": err.Error()})
			return
		}
		order.Status = input.Status
		writeJSON(w, 200, order)
		return
	}
	if len(parts) != 2 {
		writeJSON(w, 404, map[string]string{"error": "Ruta no encontrada"})
		return
	}
	switch r.Method {
	case http.MethodGet:
		writeJSON(w, 200, order)
	case http.MethodPut:
		updated, decodeErr := readOrder(r)
		if decodeErr != nil || strings.TrimSpace(updated.Item) == "" || updated.Quantity < 1 {
			writeJSON(w, 400, map[string]string{"error": "El producto y la cantidad deben ser válidos"})
			return
		}
		if updated.Status == "" {
			updated.Status = order.Status
		}
		if err := db.Model(&order).Updates(Order{
			Item: updated.Item, Quantity: updated.Quantity, Status: updated.Status,
		}).Error; err != nil {
			writeJSON(w, 500, map[string]string{"error": err.Error()})
			return
		}
		updated.ID, updated.CreatedAt = order.ID, order.CreatedAt
		writeJSON(w, 200, updated)
	case http.MethodDelete:
		if err := db.Delete(&order).Error; err != nil {
			writeJSON(w, 500, map[string]string{"error": err.Error()})
			return
		}
		writeJSON(w, 200, map[string]string{"message": "Pedido eliminado"})
	default:
		writeJSON(w, 405, map[string]string{"error": "Método no permitido"})
	}
}

func openDatabase() (*gorm.DB, error) {
	if os.Getenv("DB_ENGINE") == "postgres" {
		dsn := url.URL{
			Scheme:   "postgres",
			User:     url.UserPassword(os.Getenv("DB_USER"), os.Getenv("DB_PASSWORD")),
			Host:     os.Getenv("DB_HOST") + ":5432",
			Path:     "/" + os.Getenv("DB_NAME"),
			RawQuery: "sslmode=require",
		}
		return gorm.Open(postgres.Open(dsn.String()), &gorm.Config{})
	}
	dbPath := os.Getenv("DB_PATH")
	if dbPath == "" {
		dbPath = "/data/orders.db"
	}
	if err := os.MkdirAll(filepath.Dir(dbPath), 0755); err != nil {
		return nil, err
	}
	return gorm.Open(sqlite.Open(dbPath), &gorm.Config{})
}

func main() {
	var err error
	db, err = openDatabase()
	if err != nil {
		log.Fatal(err)
	}
	if err = db.AutoMigrate(&Order{}); err != nil {
		log.Fatal(err)
	}
	log.Print("API de pedidos activa en el puerto 8002")
	http.HandleFunc("/", ordersHandler)
	log.Fatal(http.ListenAndServe(":8002", nil))
}
