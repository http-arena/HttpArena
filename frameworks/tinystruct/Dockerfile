FROM maven:3.9-eclipse-temurin-25 AS build
WORKDIR /app
COPY pom.xml .
RUN mvn -B -q dependency:go-offline
COPY src ./src
# package compiles to target/classes and copies tinystruct, the Netty module and their jars into lib/
RUN mvn -B -q package -DskipTests

FROM eclipse-temurin:25-jre
WORKDIR /app
COPY --from=build /app/target/classes ./target/classes
COPY --from=build /app/lib ./lib
EXPOSE 8080
# Same classpath and main class that tinystruct's generated bin/dispatcher uses.
ENTRYPOINT ["java", "-XX:+UseZGC", "-cp", "target/classes:lib/*", "org.tinystruct.system.Dispatcher", \
            "start", "--import", "org.tinystruct.system.NettyHttpServer", "--import", "httparena.Benchmark", \
            "--server-port", "8080"]
