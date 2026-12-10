# Builds the Finanças server. The build context is the repository root:
#   docker build -f Server/Dockerfile .
FROM swift:6.2-noble AS build
RUN apt-get update && apt-get install -y --no-install-recommends libsqlite3-dev && rm -rf /var/lib/apt/lists/*
WORKDIR /src
# Only what the server needs: the money rules and the server package. The app's screens stay out.
COPY Package.swift ./
COPY Sources/CSQLite Sources/CSQLite
COPY Sources/FinancasCore Sources/FinancasCore
COPY Tests/FinancasCoreTests Tests/FinancasCoreTests
COPY Server/Package.swift Server/Package.resolved Server/
COPY Server/Sources Server/Sources
COPY Server/Tests Server/Tests
WORKDIR /src/Server
RUN swift build -c release --static-swift-stdlib --product financas-server \
    && cp "$(swift build -c release --static-swift-stdlib --show-bin-path)/financas-server" /financas-server

FROM ubuntu:24.04
# tzdata: "today" follows TZ. curl: the health check.
RUN apt-get update && apt-get install -y --no-install-recommends libsqlite3-0 tzdata ca-certificates curl \
    && rm -rf /var/lib/apt/lists/*
COPY --from=build /financas-server /usr/local/bin/financas-server
ENV HOST=0.0.0.0 PORT=8080 FINANCAS_DATABASE=/data/financas.sqlite
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
    CMD curl -fsS "http://127.0.0.1:${PORT}/health" || exit 1
ENTRYPOINT ["financas-server"]
