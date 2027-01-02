FROM golang:1.27.5-alpine AS build
WORKDIR /src
COPY main.go recovery.go ./
RUN CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags="-s -w" -o /recovery recovery.go
COPY public/ public/
RUN mkdir -p /private && chown 10001:10001 /private && chmod 700 /private && mkdir -p /data && chown 10001:10001 /data && chmod 700 /data && CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags="-s -w" -o /mimaji main.go
RUN test -s /etc/ssl/certs/ca-certificates.crt || apk add --no-cache ca-certificates
FROM scratch
COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
LABEL org.opencontainers.image.title="Mimaji" org.opencontainers.image.version="1.3.1"
COPY --from=build /mimaji /mimaji
COPY --from=build /recovery /recovery
COPY --from=build --chown=10001:10001 /data /data
COPY --from=build --chown=10001:10001 /data /backups
COPY --from=build --chown=10001:10001 /private /run/mimaji-private
ENV DATA_DIR=/data
USER 10001:10001
EXPOSE 8080
VOLUME ["/data"]
ENTRYPOINT ["/mimaji"]
