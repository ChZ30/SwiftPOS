# ---- build stage ----
FROM swift:6.0-noble AS build
WORKDIR /build
COPY Package.* ./
RUN swift package resolve
COPY . .
RUN swift build -c release --static-swift-stdlib

WORKDIR /staging
RUN cp "$(swift build --package-path /build -c release --show-bin-path)/SwiftPOS" ./ \
 && cp -r /build/Resources ./Resources \
 && cp -r /build/Public ./Public

# ---- runtime stage ----
FROM ubuntu:noble
RUN apt-get -q update \
 && apt-get -q install -y ca-certificates tzdata \
 && rm -rf /var/lib/apt/lists/*
RUN useradd --user-group --create-home --system --home-dir /app vapor
WORKDIR /app
COPY --from=build --chown=vapor:vapor /staging /app
USER vapor:vapor
EXPOSE 8080
ENTRYPOINT ["./SwiftPOS"]
CMD ["serve", "--env", "production", "--hostname", "0.0.0.0", "--port", "8080"]
