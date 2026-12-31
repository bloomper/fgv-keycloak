# syntax=docker.io/docker/dockerfile:1

ARG KEYCLOAK_VERSION=26.8

FROM --platform=$BUILDPLATFORM eclipse-temurin:25-jdk AS providers

WORKDIR /src

COPY providers ./

RUN ./gradlew --no-daemon -q build

FROM --platform=$BUILDPLATFORM node:26-bookworm AS theme

RUN apt-get update -qq \
    && apt-get install -y -qq --no-install-recommends maven openjdk-17-jdk-headless \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src

COPY theme ./

RUN npm ci --no-audit --no-fund --loglevel=error && npm run build-keycloak-theme

# Leaked passwords (SecLists, MIT license) and FGV's own obvious ones. The password policy already refuses anything shorter
# than 12 characters, so those are left out. Keycloak can't read a file with invalid UTF-8, and ignores case.
FROM --platform=$BUILDPLATFORM debian:bookworm-slim AS password-blacklist

WORKDIR /src

ADD --checksum=sha256:c95989fecfae9c91aa9f5c730344d5cabd6335bb094c9c60aba16bf1742a72fe \
    https://raw.githubusercontent.com/danielmiessler/SecLists/e867fc0b911d71645f081e66070e0bae35ba6a94/Passwords/Common-Credentials/xato-net-10-million-passwords.txt \
    leaked.txt
COPY password-blacklist/fgv.txt ./

RUN cat leaked.txt fgv.txt \
    | tr -d '\r' \
    | iconv -f UTF-8 -t UTF-8 -c \
    | LC_ALL=C.UTF-8 sed -nE 's/^.{12,128}$/\L&/p' \
    | LC_ALL=C sort -u > common-passwords.txt \
    && test "$(wc -l < common-passwords.txt)" -gt 400000

FROM quay.io/keycloak/keycloak:${KEYCLOAK_VERSION}

# The size of the RSA keys Keycloak generates for new realms, the master realm included (its own default is 2048)
ENV KC_SPI_KEYS__RSA_GENERATED__KEY_SIZE=3072 \
    KC_SPI_KEYS__RSA_ENC_GENERATED__KEY_SIZE=3072

COPY --from=providers --chown=1000:0 /src/build/libs/*.jar /opt/keycloak/providers/
COPY --from=theme --chown=1000:0 /src/dist_keycloak/keycloak-theme-for-kc-all-other-versions.jar /opt/keycloak/providers/
COPY --chown=1000:0 realm/fgv.json /opt/keycloak/data/import/fgv.json
COPY --from=password-blacklist --chown=1000:0 /src/common-passwords.txt /opt/keycloak/data/password-blacklists/common-passwords.txt
