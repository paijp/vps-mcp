#!/bin/sh
# tools.sh — the extra command-line tools every container is expected to carry,
# as the single source of truth shared by scripts/ensure-tools.sh (which
# installs the missing ones during `make mcpupdate`), scripts/check-installed.sh
# (which reports them) and container/Containerfile (which bakes them into the
# image). Sourced, not executed.
#
# These are what exec_command reaches for when diagnosing a live container; the
# Rocky base image ships few of them. One entry per line:
#
#   <command>  <Rocky package>  <Debian package>
#
# The command is what is actually tested — `sqlite3` comes from the `sqlite`
# package and `ps` from `procps-ng`, so package names alone would not tell you
# whether the binary is there. Containers are Rocky Linux (dnf) unless built
# from Containerfile.debian (apt); the column used depends on the container.

MCP_TOOLS='
ss       iproute     iproute2
ps       procps-ng   procps
lsof     lsof        lsof
sqlite3  sqlite      sqlite3
jq       jq          jq
git      git-core    git
make     make        make
rsync    rsync       rsync
dig      bind-utils  bind9-dnsutils
'
