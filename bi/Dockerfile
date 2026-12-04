# syntax=docker/dockerfile:1
# Metabase with the community InterSystems IRIS driver (Siddardar/metabase-iris-driver v0.4-beta, MIT), both pinned:
# a newer Metabase may not load this driver. Compose profile "bi" (docker compose --profile bi up -d).
# The driver ignores query parameters (every filtered question failed) and maps TIMESTAMP to a time of day:
# iris-jdbc-fixes.patch fixes its Clojure source, and the compiled classes of the driver namespace are removed so that
# Metabase loads the fixed source.
FROM alpine:3.20 AS driver
RUN apk add --no-cache zip unzip patch
ADD --checksum=sha256:4e5a23874e7a757a6e87eeec76fed76192ce88b0a4510f72b8252c4a3dfba2b6 \
    https://github.com/Siddardar/metabase-iris-driver/releases/download/v0.4-beta/iris-jdbc.metabase-driver.jar \
    /build/driver.jar
COPY iris-jdbc-fixes.patch /build/
RUN mkdir /build/jar && cd /build/jar && unzip -q ../driver.jar \
 && rm -f metabase/driver/iris_jdbc*.class \
 && patch -p1 < ../iris-jdbc-fixes.patch \
 && zip -qr -X ../iris-jdbc.metabase-driver.jar .

FROM metabase/metabase:v0.65.8.2
COPY --from=driver --chmod=644 /build/iris-jdbc.metabase-driver.jar /plugins/iris-jdbc.metabase-driver.jar
