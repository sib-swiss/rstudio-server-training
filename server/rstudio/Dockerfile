# Server-only layer on top of the course image: adds the goose coding agent
# and creates the course accounts and group directories at container start. Built on the server by
# compose.yaml, so the public image participants run locally stays unchanged.
# No default for BASE_IMAGE on purpose: compose.yaml always passes it from the
# rstudio_base_image variable, and a default here would be a silent way to boot
# one course's image for a different course.
ARG BASE_IMAGE
FROM ${BASE_IMAGE}

ARG GOOSE_VERSION=v1.53.0
# x86_64 or aarch64, passed by compose.yaml from the architecture variable.
# goose publishes both for linux-gnu.
ARG GOOSE_ARCH=x86_64
RUN apt-get update \
    && apt-get install -y --no-install-recommends acl bzip2 ca-certificates curl \
    && rm -rf /var/lib/apt/lists/* \
    && curl -fsSL -o /tmp/goose.tar.bz2 "https://github.com/aaif-goose/goose/releases/download/${GOOSE_VERSION}/goose-${GOOSE_ARCH}-unknown-linux-gnu.tar.bz2" \
    && tar -xjf /tmp/goose.tar.bz2 -C /usr/local/bin ./goose \
    && rm /tmp/goose.tar.bz2 \
    && goose --version

# runs after rocker's own 01_set_env and 02_userconf
COPY course_users.sh /etc/cont-init.d/03_course_users
