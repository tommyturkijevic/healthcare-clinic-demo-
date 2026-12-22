# Built by Agent Manager (amp-docker workflow) from this directory.
FROM ballerina/ballerina:2201.14.1 AS build
USER root
WORKDIR /src
# Dependencies.toml (if present) is the lock generated in this image: services/*/lock.sh
COPY Ballerina.toml Dependencies.toml* *.bal ./
RUN bal build

FROM eclipse-temurin:25-jre-alpine
WORKDIR /app
COPY --from=build /src/target/bin/clinical_agent.jar app.jar
COPY openapi.yaml /openapi.yaml
COPY entrypoint.sh /app/entrypoint.sh
RUN adduser -D -u 10014 agent
USER 10014
EXPOSE 8000
ENTRYPOINT ["/app/entrypoint.sh"]
