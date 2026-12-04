ARG SCO_IMAGE=containers.intersystems.com/intersystems/supplychainorchestrator-community:2026.1-1.7.3
FROM ${SCO_IMAGE}

WORKDIR /opt/irisbuild

# IPM (InterSystems Package Manager) in %SYS, mapped to every namespace. Its own layer, so code changes
# below do not download it again. Needs internet access during the build.
COPY --chown=irisowner:irisowner ipm.script ipm.script
RUN iris start IRIS \
 && iris session IRIS < ipm.script \
 && iris stop IRIS quietly

# Fetch the official CrunchCo CSVs from a pinned commit and check them against the versioned sha256 manifest
# (kept out of git and IPM to keep packages small).
COPY --chown=irisowner:irisowner scripts/fetch_dataset.sh scripts/fetch_dataset.sh
COPY --chown=irisowner:irisowner data/crunchco.sha256 data/crunchco.sha256
RUN bash scripts/fetch_dataset.sh /opt/irisbuild/data/crunchco

COPY --chown=irisowner:irisowner src src
COPY --chown=irisowner:irisowner data data
COPY --chown=irisowner:irisowner iris.script iris.script

# Install Monday Brief into the SC namespace at build time (see iris.script for the order of the steps).
# iris.script terminates with a non-zero exit code on any error, so a broken install fails the build.
# /tmp/mondaybrief.building (this step only) keeps the Monday Brief risk engine service idle: no issue in the image.
RUN touch /tmp/mondaybrief.building \
 && iris start IRIS \
 && iris session IRIS < iris.script \
 && iris stop IRIS quietly \
 && rm /tmp/mondaybrief.building
