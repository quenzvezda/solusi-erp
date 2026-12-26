# syntax=docker/dockerfile:1

# Bytecode Java sama untuk semua arsitektur, jadi tahap build selalu memakai
# arsitektur mesin build. Hanya image akhir yang mengikuti --platform.
FROM --platform=$BUILDPLATFORM eclipse-temurin:21-jdk-noble AS build
WORKDIR /src
COPY mvnw pom.xml ./
COPY .mvn .mvn
COPY src src
# Dependensi dipisah dari kode ERP, sehingga deploy berikutnya hanya mengunduh
# layer kecil berisi kode yang berubah.
RUN --mount=type=cache,target=/root/.m2 \
    ./mvnw -B -q package -Dmaven.test.skip=true \
    && mv target/solusi-program-erp-*.jar app.jar \
    && java -Djarmode=tools -jar app.jar extract --layers --destination /layers

FROM eclipse-temurin:21-jre-noble
RUN groupadd --gid 10001 erp \
    && useradd --uid 10001 --gid erp --create-home --shell /usr/sbin/nologin erp \
    && install -d -o erp -g erp /app/logs
WORKDIR /app
COPY --from=build /layers/dependencies/ ./
COPY --from=build /layers/spring-boot-loader/ ./
COPY --from=build /layers/snapshot-dependencies/ ./
COPY --from=build /layers/application/ ./

# Angka, bukan nama, supaya Kubernetes bisa memastikan proses bukan root.
USER 10001:10001
EXPOSE 8080
# Hanya /app/logs dan /tmp yang ditulis; sisanya boleh read-only.
VOLUME ["/app/logs", "/tmp"]

# Heap paling banyak separuh limit memori container; sisanya untuk metaspace,
# thread, dan buffer. Kehabisan memori menghentikan proses supaya di-restart.
ENTRYPOINT ["java", "-XX:MaxRAMPercentage=50", "-XX:+ExitOnOutOfMemoryError", "-jar", "app.jar"]
