FROM ballerina/ballerina:2201.14.1 AS build
USER root
WORKDIR /src
# Dependencies.toml (if present) is the lock generated in this image: services/*/lock.sh
COPY Ballerina.toml Dependencies.toml* *.bal ./
RUN bal build

FROM eclipse-temurin:25-jre-alpine
WORKDIR /app
COPY --from=build /src/target/bin/fhir_facade.jar app.jar
RUN adduser -D -u 10014 facade
USER 10014
EXPOSE 8080
ENTRYPOINT ["java", "-XX:MaxRAMPercentage=70", "-jar", "app.jar"]
