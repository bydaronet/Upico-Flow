# Multi-stage build for the Upico-Flow BFF.
# Two final targets are exposed: `server` (the BFF) and `mockv4` (the v4 mock).
# Select with: docker build --target server (or mockv4).

# ---- build stage ----
FROM golang:1.23-alpine AS build
WORKDIR /src

# Cache module metadata first. We copy go.mod (and go.sum IF it exists — the
# trailing glob keeps the COPY from failing when no go.sum is committed yet).
COPY go.mod go.su[m] ./

# Then the full source.
COPY . .

# Resolve/download dependencies. With a committed go.sum this is a no-op verify;
# without one it generates go.sum inside the build context (the repo ships go.mod
# with pinned require versions; the user runs `go mod tidy` to commit go.sum).
RUN go mod download all

# Build both binaries (CGO off for a static, scratch-friendly artifact).
RUN CGO_ENABLED=0 GOOS=linux go build -o /out/server ./cmd/server
RUN CGO_ENABLED=0 GOOS=linux go build -o /out/mockv4 ./cmd/mockv4

# ---- BFF server image ----
FROM alpine:3.20 AS server
# Copy the CA bundle from the build image instead of `apk add ca-certificates`:
# no network at this stage (works behind a TLS-intercepting proxy) and faster.
COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=build /out/server /usr/local/bin/server
EXPOSE 8080
ENTRYPOINT ["/usr/local/bin/server"]

# ---- mock v4 image ----
FROM alpine:3.20 AS mockv4
COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=build /out/mockv4 /usr/local/bin/mockv4
EXPOSE 8081
ENTRYPOINT ["/usr/local/bin/mockv4"]
