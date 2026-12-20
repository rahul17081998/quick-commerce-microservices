# Quick Commerce – Microservices Grocery Delivery Backend

A quick-commerce (10-minute grocery delivery) platform built as event-driven
microservices, with a React storefront and admin panel.

## Tech stack

| Layer | Technology |
|---|---|
| Backend | Java 21, Spring Boot 3, Spring Cloud (Gateway, Eureka, Config Server, OpenFeign) |
| Data | MongoDB (one database per service), Redis (cache, cart, rate limiting, token blacklist) |
| Messaging | Apache Kafka |
| Auth | JWT (validated once at the gateway), BCrypt, OTP email verification |
| Payments | Razorpay (test mode) and in-app wallet |
| Frontend | React 18, Vite, Tailwind CSS, Zustand |
| Observability | Prometheus, Grafana, exporters |
| CI/CD | GitHub Actions: build, tests, CodeQL, secret scan, dependency audit |

## Architecture

```
React UI ──► API Gateway ──► auth · user · product · inventory · cart · coupon
              (JWT, rate      order · payment · delivery · review · notification
               limiting)              │
                                      ▼
                          Kafka events · MongoDB · Redis
```

- All traffic enters through the **API Gateway**, which validates the JWT and
  passes the caller's identity to downstream services.
- Services find each other through **Eureka** and load shared settings from the
  **Config Server**.
- Services communicate asynchronously through **Kafka** events (for example,
  user registered → welcome email, order placed → stock reserved).
- Guests can browse products and fill a cart; signing in is required to check
  out, pay or write reviews.

## Services

| Service | Responsibility |
|---|---|
| `api-gateway` | Routing, JWT validation, rate limiting |
| `eureka-server` / `config-server` | Service discovery / centralised configuration |
| `auth-service` | Signup, login, OTP, tokens, password reset |
| `user-service` | Profiles and addresses |
| `product-service` | Catalogue, categories, search, images |
| `inventory-service` | Stock levels and reservations |
| `cart-service` | Cart and coupon application |
| `coupon-service` | Coupon rules and validation |
| `order-service` | Order lifecycle |
| `payment-service` | Razorpay and wallet payments, refunds |
| `delivery-service` | Delivery partner assignment and tracking |
| `review-service` | Product ratings and reviews |
| `notification-service` | Email notifications |

## Project structure

```
backend/          Maven multi-module project (one module per service)
  scripts/        start / stop / infrastructure-check scripts
  docker/         Docker Compose files for local infrastructure and monitoring
frontend/         React application
ci/               CI/CD pipeline scripts
deploy.config     CI/CD switches
```

## Running locally

Prerequisites: Java 21, Maven, Docker, Node 20.

```bash
# 1. Configure environment: copy the example and fill in your own values
cp backend/.env.example backend/.env.dev

# 2. Build
cd backend && mvn clean install -DskipTests

# 3. Start infrastructure and all services
./scripts/start.sh dev

# 4. Start the UI (in another terminal)
cd frontend && npm ci && npm run dev
```

Stop everything with `./scripts/stop.sh dev`.

## Configuration

All secrets (database, Redis, JWT, payment and email credentials) come from
environment variables in `backend/.env.*` files, which are **never committed**.
`backend/.env.example` lists the variables you need.

## License

For learning and portfolio purposes.
