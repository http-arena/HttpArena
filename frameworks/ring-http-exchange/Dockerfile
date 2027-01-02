FROM openjdk:28-ea-jdk-trixie AS builder
RUN apt-get update && apt-get install -y wget && \
    wget -qO /usr/local/bin/lein https://raw.githubusercontent.com/technomancy/leiningen/stable/bin/lein && \
    chmod +x /usr/local/bin/lein && \
    lein version
WORKDIR /app
ENV LEIN_SNAPSHOTS_IN_RELEASE=true
ENV JDK_JAVA_OPTIONS="--enable-preview"
COPY project.clj ./
COPY resources ./resources
RUN lein deps
COPY src ./src
RUN lein with-profile uberjar uberjar

FROM openjdk:28-ea-slim-trixie
RUN mkdir -p /data/static
WORKDIR /app
COPY --from=builder /app/target/ring-0.1.0-standalone.jar /app/app.jar

EXPOSE 8080 8081

ENTRYPOINT ["java", "--enable-preview", "-jar", "app.jar"]
