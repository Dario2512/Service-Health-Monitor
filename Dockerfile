# Two-stage build. The first stage has the whole Go toolchain and is large;
# nothing from it reaches the image you ship. The second stage starts from
# almost nothing and receives only the compiled binary.
#
# You will need to change very little here. The parts to read carefully are the
# -ldflags line, which stamps the version information into the binary, and the
# ENTRYPOINT, which must still start your program.

# ---- stage 1: compile -------------------------------------------------------
# The compile stage runs on the build machine's own architecture and
# cross-compiles for the target, which Go does natively; only the small run
# stage is emulated when building for another architecture.
FROM --platform=$BUILDPLATFORM golang:1.27-alpine AS build
WORKDIR /src

# Copy the module files first and download dependencies as their own layer.
# Docker caches that layer, so editing your source does not re-download anything.
COPY go.mod go.sum* ./
RUN go mod download

COPY . .

# COMMIT and BUILT_AT are supplied by the CI workflow; see .github/workflows/ci.yml.
ARG COMMIT=dev
ARG BUILT_AT=unknown
# Set by CI from a v* tag (v0.1 -> 0.1.0); other builds keep the default in
# internal/version.
ARG VERSION=0.0.0-dev
# Set by buildx for each platform being built (linux/amd64, linux/arm64).
ARG TARGETOS
ARG TARGETARCH

# CGO_ENABLED=0 produces a static binary that runs on Alpine with no extra
# libraries. -s -w strip debug information and shrink the result.
# -X sets a string variable at link time: this is how the build stamps itself.
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH go build \
      -ldflags="-s -w \
        -X atad-project/internal/version.Version=${VERSION} \
        -X atad-project/internal/version.Commit=${COMMIT} \
        -X atad-project/internal/version.BuiltAt=${BUILT_AT}" \
      -o /app ./cmd/app

# ---- stage 2: run -----------------------------------------------------------
FROM alpine:3.21

LABEL org.opencontainers.image.title="Service Health Monitor" \
      org.opencontainers.image.authors="Friskan Dario <dario.friskan@student.upt.ro>" \
      org.opencontainers.image.source="https://github.com/Dario2512/Service-Health-Monitor"

# Run as an unprivileged user. A container process that does not need root
# should not have it.
RUN adduser -D -u 10001 app && mkdir /data && chown app /data

# State and the alert file live in /data. Mount a volume there
# (-v monitor-data:/data) to keep history and incidents across containers;
# without one they survive a restart of the container but not its removal.
ENV DATA_FILE=/data/monitor.json \
    ALERT_FILE=/data/alerts.jsonl

COPY --from=build /app /usr/local/bin/app
USER app

# Every project is a service on 8080; the contract requires this line.
EXPOSE 8080

ENTRYPOINT ["/usr/local/bin/app"]
