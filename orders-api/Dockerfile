FROM golang:1.23-alpine AS build
WORKDIR /app
COPY go.mod main.go ./
RUN go mod tidy && CGO_ENABLED=0 go build -o /orders-api .
FROM alpine:3.21
WORKDIR /app
COPY --from=build /orders-api .
EXPOSE 8002
CMD ["./orders-api"]
