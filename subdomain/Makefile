# https://github.com/paijp/vps-subdomain-mcp

IMAGE ?= vps-mcp:latest

# After %.setupdone runs, DOMAIN and IP are stored in /etc/vps-mcp/host.env.
# Subsequent targets read them automatically — no need to pass DOMAIN on the
# command line.
DOMAIN ?= $(shell grep '^DOMAIN=' /etc/vps-mcp/host.env 2>/dev/null | cut -d= -f2)
IP     ?= $(shell grep '^IP='     /etc/vps-mcp/host.env 2>/dev/null | cut -d= -f2)

# Parse "word1__word2" stems
ip_of     = $(word 1,$(subst __, ,$(1)))
domain_of = $(word 2,$(subst __, ,$(1)))
sub_of    = $(word 1,$(subst __, ,$(1)))
email_of  = $(word 2,$(subst __, ,$(1)))

.DEFAULT_GOAL := help

# The command a person ran, recorded in each container's journal by the update
# targets (sub-makes inherit it through the environment).
export VPS_MCP_GOAL ?= $(MAKECMDGOALS)

# Distro Go packages (Debian, Rocky) ship GOTOOLCHAIN=local in go.env, so a
# go.mod newer than the packaged Go fails to build. auto lets go fetch the
# toolchain go.mod asks for (from proxy.golang.org) when the local one is older.
export GOTOOLCHAIN ?= auto

.PHONY: help image install-binaries install-services list mcpupdate check checkall updatehost updateall mcpstage autostage hostcheck zonecheck zonebump

# ── help ──────────────────────────────────────────────────────────────────────

help:
	@printf "vps-subdomain-mcp — VPS seminar container management\n\n"
	@printf "Host setup (run once as root):\n"
	@printf "  make 203.0.113.1__example.com.setupdone\n"
	@printf "      Hostname, BIND wildcard DNS, vpsmcp-net, proxy sockets, nftables.\n"
	@printf "      After this, DOMAIN is read from /etc/vps-mcp/host.env automatically.\n\n"
	@printf "Optional hardening:\n"
	@printf "  make sshsec.done          Disable SSH password auth + install fail2ban\n\n"
	@printf "Rebuild components individually:\n"
	@printf "  make image                Build container image\n"
	@printf "  make install-binaries     Build and install Go proxy binaries\n"
	@printf "  make install-services     (Re)install socket units and nftables\n\n"
	@printf "Container management:\n"
	@printf "  make oauth__admin@example.com.done     Create GitHub-login broker (needs /etc/vps-mcp/oauth.env)\n"
	@printf "  make alice__alice@example.com.done     Create VPS for alice\n"
	@printf "  make default__admin@example.com.done   Create default container (serves parent domain)\n"
	@printf "  make list                              List running VPS containers\n\n"
	@printf "Update the MCP app (container/mcp, Go):\n"
	@printf "  make image                Rebuild the image (affects ONLY containers created later)\n"
	@printf "  make mcpstage             Stage a new build in ALL running containers; each adopts it at its\n"
	@printf "                            next mcp-server start (weekly reboot at the latest), no restart now\n"
	@printf "  make autostage            Run mcpstage daily from this checkout (timer; never pulls)\n"
	@printf "  make mcpupdate            Update ALL running containers in place (go build + cp + restart,\n"
	@printf "                            plus any missing diagnostic tools: ss, ps, lsof, sqlite3, jq)\n"
	@printf "  make alice.mcpupdate      Update a single running container (stem -> <stem>-web)\n"
	@printf "      Run BOTH 'make image' and 'make mcpupdate' to cover future and existing containers.\n\n"
	@printf "  make updatehost           install-binaries + install-services + image + autostage (in place)\n"
	@printf "  make updateall            updatehost + mcpupdate (also every running MCP container)\n\n"
	@printf "Refresh the MCP app's pinned dependencies (supply-chain safe):\n"
	@printf "Read-only health/security check of this host and its containers:\n"
	@printf "  make hostcheck\n"
	@printf "      Prints versions, settings and counts only (no log contents or\n"
	@printf "      IP addresses): kernel/reboot-needed, pending updates, dnf-automatic\n"
	@printf "      and reboot timers, journald, effective sshd password auth, NoisyTCP\n"
	@printf "      mitigation state, packages of interest, and one line per running\n"
	@printf "      container (nginx/http2, php-fpm, httpd/mod_http2, nodejs, java).\n"
	@printf "      Safe to paste when asking for a review.\n\n"
	@printf "Zone serial (DNS secondaries):\n"
	@printf "  make zonecheck            Compare this zone with the secondaries (serial, records, DKIM key)\n"
	@printf "  make zonebump             Raise the serial above the secondaries' and reload (contents unchanged)\n\n"
	@printf "Check installed files against this checkout:\n"
	@printf "  make check\n"
	@printf "      Summary: one status line (OK/DIFFER/MISSING) per file for the\n"
	@printf "      installed proxy units, nftables, BIND/opendkim/dnf-automatic\n"
	@printf "      configs, the container image's MCP app, and the files baked into\n"
	@printf "      every running <name>-web container. Also runs 'nginx -t' inside\n"
	@printf "      each container, and reports any missing diagnostic tool\n"
	@printf "      (ss/ps/lsof/sqlite3/jq). The nginx configs also print HOW they differ,\n"
	@printf "      but only for the repo's own content — location blocks you add\n"
	@printf "      locally are ignored, so only real drift in shipped content\n"
	@printf "      (the kind that takes the server down) shows; everything else\n"
	@printf "      just says same-or-different.\n"
	@printf "  make checkall\n"
	@printf "      Same checks, but print the full diff for EVERY differing file.\n"
	@printf "  make alice.check\n"
	@printf "      Verbose check of a single container (stem -> <stem>-web);\n"
	@printf "      skips the host-side checks.\n\n"
	@printf "Variables:\n"
	@printf "  IMAGE   Container image tag (default: vps-mcp:latest)\n"

# ── host setup ────────────────────────────────────────────────────────────────
# Usage: make 203.0.113.1__example.com.setupdone
#
# 1. Set hostname to <domain>
# 2. Write /etc/vps-mcp/host.env  (DOMAIN, IP)
# 3. Install BIND9, configure wildcard zone with secondary NS, reload
# 4. Create vpsmcp-net Podman network (10.89.0.0/24, DNS disabled)
# 5. Build container image
# 6. Install Go proxy binaries
# 7. Install proxy socket units + nftables (with proxy user UID substitution)

%.setupdone:
	$(eval _IP     := $(call ip_of,$*))
	$(eval _DOMAIN := $(call domain_of,$*))
	@test -n "$(_IP)"     || { echo "Error: format is  IP__DOMAIN.setupdone  e.g. 203.0.113.1__example.com.setupdone"; exit 1; }
	@test -n "$(_DOMAIN)" || { echo "Error: format is  IP__DOMAIN.setupdone  e.g. 203.0.113.1__example.com.setupdone"; exit 1; }
	hostnamectl set-hostname $(_DOMAIN)
	mkdir -p /etc/vps-mcp
	printf 'DOMAIN=%s\nIP=%s\n' "$(_DOMAIN)" "$(_IP)" > /etc/vps-mcp/host.env
	if [ ! -e /etc/vps-mcp/oauth.env ]; then \
	    printf 'GITHUB_CLIENT_ID=...\nGITHUB_CLIENT_SECRET=...\n' > /etc/vps-mcp/oauth.env; \
	    chmod 600 /etc/vps-mcp/oauth.env; \
	    echo "Created /etc/vps-mcp/oauth.env template — fill in GitHub OAuth App credentials before 'make oauth__...done'."; \
	fi
	if [ ! -e /swapfile ]; then \
	    fallocate -l 1G /swapfile || dd if=/dev/zero of=/swapfile bs=1M count=1024; \
	    chmod 600 /swapfile; \
	    mkswap /swapfile; \
	    swapon /swapfile; \
	    grep -qF '/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab; \
	fi
	if command -v apt-get >/dev/null 2>&1; then \
	    apt-get update; \
	    apt-get upgrade -y; \
	    apt-get install -y bind9 podman golang-go postfix opendkim opendkim-tools unattended-upgrades chrony curl bind9-dnsutils; \
	    BIND_ZONE_DIR=/etc/bind/zones; \
	    BIND_CONF=/etc/bind/named.conf.local; \
	elif command -v dnf >/dev/null 2>&1; then \
	    dnf install -y epel-release || dnf install -y "https://dl.fedoraproject.org/pub/epel/epel-release-latest-$$(rpm -E %rhel).noarch.rpm"; \
	    dnf upgrade -y; \
	    dnf install -y bind bind-utils podman golang postfix opendkim opendkim-tools dnf-automatic; \
	    BIND_ZONE_DIR=/var/named; \
	    mkdir -p /etc/named; \
	    BIND_CONF=/etc/named/named.conf.local; \
	    install -m 644 host/bind/named.conf.tmpl /etc/named.conf; \
	else echo "Error: no supported package manager (apt-get or dnf)"; exit 1; fi; \
	mkdir -p $$BIND_ZONE_DIR; \
	_SERIAL=$$(sh scripts/zone-tool.sh serial $(_DOMAIN) $$BIND_ZONE_DIR/$(_DOMAIN).zone); \
	sed -e 's|__IP__|$(_IP)|g' \
	    -e 's|__DOMAIN__|$(_DOMAIN)|g' \
	    -e "s|__SERIAL__|$$_SERIAL|g" \
	    host/bind/zone.tmpl > $$BIND_ZONE_DIR/$(_DOMAIN).zone; \
	sed -e 's|__DOMAIN__|$(_DOMAIN)|g' \
	    -e "s|__BIND_ZONE_DIR__|$$BIND_ZONE_DIR|g" \
	    host/bind/named.conf.local.tmpl > $$BIND_CONF; \
	_BINDGRP=named; getent group named >/dev/null || _BINDGRP=bind; \
	chgrp $$_BINDGRP $$BIND_ZONE_DIR/$(_DOMAIN).zone $$BIND_CONF; \
	chmod 640 $$BIND_ZONE_DIR/$(_DOMAIN).zone $$BIND_CONF 2>/dev/null || true
	systemctl enable --now named
	rndc reload 2>/dev/null || true
	mkdir -p /etc/opendkim/keys/$(_DOMAIN); \
	if [ ! -f /etc/opendkim/keys/$(_DOMAIN)/mail.private ]; then \
	    opendkim-genkey -b 2048 -D /etc/opendkim/keys/$(_DOMAIN)/ -d $(_DOMAIN) -s mail; \
	    chown -R opendkim:opendkim /etc/opendkim/keys; \
	fi; \
	if command -v apt-get >/dev/null 2>&1; then _ZF=/etc/bind/zones/$(_DOMAIN).zone; else _ZF=/var/named/$(_DOMAIN).zone; fi; \
	_SUM=$$(md5sum < $$_ZF); \
	grep -qF 'mail._domainkey' $$_ZF || cat /etc/opendkim/keys/$(_DOMAIN)/mail.txt >> $$_ZF; \
	grep -qF 'v=spf1'          $$_ZF || printf '@   IN TXT "v=spf1 a mx ip4:$(_IP) ~all"\n*   IN TXT "v=spf1 a mx ip4:$(_IP) ~all"\n' >> $$_ZF; \
	grep -qF 'v=DMARC1'        $$_ZF || printf '_dmarc  IN TXT "v=DMARC1; p=none; rua=mailto:postmaster@$(_DOMAIN)"\n'      >> $$_ZF; \
	if [ "$$(md5sum < $$_ZF)" != "$$_SUM" ]; then \
	    _S=$$(awk '/; serial/{print $$1; exit}' $$_ZF); \
	    sed -i "s/^\([[:space:]]*\)$$_S\([[:space:]]*; serial\)/\1$$((_S + 1))\2/" $$_ZF; \
	fi; \
	rndc reload 2>/dev/null || true; \
	rndc notify 2>/dev/null || true; \
	sed 's|__DOMAIN__|$(_DOMAIN)|g' host/opendkim/opendkim.conf.tmpl > /etc/opendkim.conf; \
	# restart, not just enable --now: apt starts the daemon at install time
	# with the distro config, and enable --now leaves that process running.
	systemctl enable opendkim; systemctl restart opendkim; \
	postconf -e "inet_interfaces = all"; \
	postconf -e "inet_protocols = ipv4"; \
	postconf -e "myhostname = $(_DOMAIN)"; \
	postconf -e "myorigin = $(_DOMAIN)"; \
	postconf -e "mynetworks = 127.0.0.0/8 10.89.0.0/24"; \
	postconf -e "smtpd_relay_restrictions = permit_mynetworks reject_unauth_destination"; \
	postconf -e "smtpd_milters = inet:127.0.0.1:8891"; \
	postconf -e "non_smtpd_milters = inet:127.0.0.1:8891"; \
	postconf -e "milter_protocol = 6"; \
	postconf -e "milter_default_action = accept"; \
	systemctl enable postfix
	systemctl restart postfix
	# firewalld (enabled by default on Rocky) keeps its own nftables table, which
	# can drop traffic vps-mcp.nft allows and rebuilds rules on start/reload,
	# wiping the vps-mcp and podman rules. vps-mcp.nft is the only firewall here.
	systemctl disable --now firewalld 2>/dev/null || true
	systemctl mask firewalld
	podman network create --subnet 10.89.0.0/24 --disable-dns vpsmcp-net 2>/dev/null || true
	systemctl enable --now podman.socket
	systemctl enable podman-restart.service
	if command -v apt-get >/dev/null 2>&1; then \
	    printf 'APT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";\n' \
	        > /etc/apt/apt.conf.d/20auto-upgrades; \
	    systemctl enable --now unattended-upgrades; \
	elif command -v dnf >/dev/null 2>&1; then \
	    install -m 644 host/dnf/automatic.conf /etc/dnf/automatic.conf; \
	    systemctl enable --now dnf-automatic.timer; \
	    systemctl disable --now dnf-makecache.timer 2>/dev/null || true; \
	fi
	# The Go MCP server is a static binary, so a golang (standard library)
	# update reaches it only through a rebuild: autostage is its counterpart of
	# dnf-automatic (daily rebuild/stage from this checkout; adopted at the
	# next mcp-server start, the weekly reboot at the latest).
	$(MAKE) --no-print-directory autostage
	# Persistent journal: without /var/log/journal the host journal lives in
	# tmpfs and is lost on reboot, making incidents (OOM, swap thrash)
	# undiagnosable after the fact.
	mkdir -p /var/log/journal
	systemctl restart systemd-journald
	# zram swap: dnf runs in every container are memory-hungry; on a small host
	# they can push the machine into disk-swap thrash (CPU + I/O pinned, SSH
	# dead). Compressed in-RAM swap absorbs those spikes far more gracefully.
	if command -v apt-get >/dev/null 2>&1; then \
	    apt-get install -y systemd-zram-generator || true; \
	elif command -v dnf >/dev/null 2>&1; then \
	    dnf install -y zram-generator || true; \
	fi
	printf '[zram0]\nzram-size = ram / 2\n' > /etc/systemd/zram-generator.conf
	systemctl daemon-reload
	systemctl start systemd-zram-setup@zram0.service 2>/dev/null || true
	install -m 644 host/systemd/vps-mcp-reboot.service /etc/systemd/system/
	install -m 644 host/systemd/vps-mcp-reboot.timer   /etc/systemd/system/
	systemctl daemon-reload
	systemctl enable --now vps-mcp-reboot.timer
	$(MAKE) image
	$(MAKE) install-binaries
	$(MAKE) install-services DOMAIN=$(_DOMAIN) IP=$(_IP)
	@touch $@

# ── image ─────────────────────────────────────────────────────────────────────

image:
	podman build -t $(IMAGE) container/

# ── install-binaries ──────────────────────────────────────────────────────────

install-binaries:
	cd proxy && go build -o /usr/local/sbin/list-containers ./cmd/list-containers
	chown root:root /usr/local/sbin/list-containers
	chmod 0755      /usr/local/sbin/list-containers
	cd proxy && go build -o /usr/local/sbin/vps-proxy       ./cmd/vps-proxy
	cd proxy && go build -o /usr/local/sbin/vps-proxy-http  ./cmd/vps-proxy-http

# ── install-services ──────────────────────────────────────────────────────────

install-services:
	@test -n "$(DOMAIN)" || \
	    { echo "Error: DOMAIN is required.  Example: make install-services DOMAIN=example.com"; exit 1; }
	mkdir -p /etc/vps-mcp
	printf 'DOMAIN=%s\nIP=%s\n' "$(DOMAIN)" "$(IP)" > /etc/vps-mcp/host.env
	useradd -r -s /sbin/nologin proxy443 2>/dev/null || true
	useradd -r -s /sbin/nologin proxy80  2>/dev/null || true
	install -m 644 host/systemd/vps-proxy443.socket  /etc/systemd/system/
	install -m 644 host/systemd/vps-proxy443.service /etc/systemd/system/
	install -m 644 host/systemd/vps-proxy80.socket   /etc/systemd/system/
	install -m 644 host/systemd/vps-proxy80.service  /etc/systemd/system/
	install -d -m 755 /etc/systemd/system/podman.service.d
	install -m 644 host/systemd/podman.service.d/vps-mcp-quiet.conf /etc/systemd/system/podman.service.d/
	systemctl daemon-reload
	systemctl try-restart podman.service
	install -m 644 host/systemd/vps-mcp-podman-upgrade.path    /etc/systemd/system/
	install -m 644 host/systemd/vps-mcp-podman-upgrade.service /etc/systemd/system/
	systemctl daemon-reload
	systemctl enable --now vps-mcp-podman-upgrade.path
	systemctl enable --now vps-proxy443.socket vps-proxy80.socket
	mkdir -p /etc/nftables.d; \
	UID443=$$(id -u proxy443); UID80=$$(id -u proxy80); UID_POSTFIX=$$(id -u postfix); \
	UID_NAMED=$$(id -u named 2>/dev/null || id -u bind 2>/dev/null || echo 0); \
	UID_CHRONY=$$(id -u chrony 2>/dev/null || id -u _chrony 2>/dev/null || echo 0); \
	UID_APT=$$(id -u _apt 2>/dev/null || echo 0); \
	sed -e "s|__UID_PROXY443__|$$UID443|g" \
	    -e "s|__UID_PROXY80__|$$UID80|g" \
	    -e "s|__UID_POSTFIX__|$$UID_POSTFIX|g" \
	    -e "s|__UID_NAMED__|$$UID_NAMED|g" \
	    -e "s|__UID_CHRONY__|$$UID_CHRONY|g" \
	    -e "s|__UID_APT__|$$UID_APT|g" \
	    host/nftables/vps-mcp.nft.tmpl > /etc/nftables.d/vps-mcp.nft
	# nftables.service loads /etc/sysconfig/nftables.conf on Rocky/RHEL and
	# /etc/nftables.conf on Debian; the include must go in the file it loads,
	# or the rules are gone after the first reboot.
	NFTCONF=/etc/nftables.conf; \
	test -f /etc/sysconfig/nftables.conf && NFTCONF=/etc/sysconfig/nftables.conf; \
	grep -qF 'include "/etc/nftables.d/*.nft"' $$NFTCONF 2>/dev/null || \
	    printf '\ninclude "/etc/nftables.d/*.nft"\n' >> $$NFTCONF; \
	sed -i 's/^flush ruleset/# flush ruleset  (disabled by vps-mcp: it wipes the podman rules on restart; vps-mcp.nft replaces its own table)/' $$NFTCONF
	systemctl enable nftables
	nft -f /etc/nftables.d/vps-mcp.nft
	# Outbound mail limits per container (client IP on the relay):
	#   - anvil: 5 messages / 20 recipients per minute (excess gets 4xx, so the
	#     container's Postfix queues and retries). Exceptions default to
	#     $$mynetworks, which includes the containers, so clear them.
	#   - vps-mcp-mailquota policy: 200 messages per day (excess gets 5xx).
	# Idempotent, so re-running install-services applies it to existing hosts.
	useradd -r -s /sbin/nologin vpsmailq 2>/dev/null || true
	install -D -m 755 host/postfix/vps-mcp-mailquota.sh /usr/local/libexec/vps-mcp-mailquota.sh
	install -d -m 700 -o vpsmailq -g vpsmailq /var/lib/vps-mcp-mailquota
	postconf -M "vps-mcp-mailquota/unix=vps-mcp-mailquota unix - n n - 0 spawn user=vpsmailq argv=/usr/local/libexec/vps-mcp-mailquota.sh"
	postconf -e "vps-mcp-mailquota_time_limit = 3600s"
	postconf -e "anvil_rate_time_unit = 60s"
	postconf -e "smtpd_client_message_rate_limit = 5"
	postconf -e "smtpd_client_recipient_rate_limit = 20"
	postconf -e "smtpd_client_event_limit_exceptions ="
	postconf -e "smtpd_end_of_data_restrictions = check_policy_service unix:private/vps-mcp-mailquota"
	systemctl reload postfix

# ── sshsec.done — optional SSH hardening ──────────────────────────────────────
# Usage: make sshsec.done
#
# Not called by setupdone — run it separately when you want to lock down SSH.
#   1. Disable password authentication (access is key-based).
#   2. Install + enable fail2ban with the nftables banaction.
#
# Explicit target, so it takes precedence over the %.done pattern rule below.
sshsec.done:
	# Harden SSH: disable password authentication (access is key-based).
	# A container compromise gives the participant root inside their container
	# and reachability to the host's :22, so password login must be off to
	# remove brute-force exposure. The drop-in's 00- prefix wins first-match;
	# validate with sshd -t before reloading so a bad config can't lock us out.
	mkdir -p /etc/ssh/sshd_config.d
	install -m 600 host/ssh/00-vps-mcp-hardening.conf /etc/ssh/sshd_config.d/00-vps-mcp-hardening.conf
	sshd -t && { systemctl reload sshd 2>/dev/null || systemctl reload ssh 2>/dev/null || true; }
	# Install fail2ban for SSH brute-force protection.
	# Uses the nftables banaction (firewalld is masked on this host).
	# The 00-vps-mcp.conf drop-in overrides the distro's 00-firewalld.conf.
	if command -v apt-get >/dev/null 2>&1; then \
	    apt-get install -y fail2ban python3-systemd; \
	elif command -v dnf >/dev/null 2>&1; then \
	    dnf install -y fail2ban; \
	fi
	mkdir -p /etc/fail2ban/jail.d
	install -m 644 host/fail2ban/jail.d/00-vps-mcp.conf /etc/fail2ban/jail.d/00-vps-mcp.conf
	systemctl enable --now fail2ban
	@touch $@

# ── container creation ────────────────────────────────────────────────────────
# Usage: make alice__alice@example.com.done
#        make default__admin@example.com.done   (serves parent domain, not default.DOMAIN)
#        make oauth__admin@example.com.done     (GitHub-login broker; needs
#                                              /etc/vps-mcp/oauth.env, see below)
# DOMAIN is read automatically from /etc/vps-mcp/host.env after setupdone.
#
# GitHub OAuth login: create the oauth container once. It is the single
# registered GitHub redirect target (https://oauth.DOMAIN/mcp/callback) and the
# only container that holds the GitHub OAuth App credentials. Put them in
# /etc/vps-mcp/oauth.env (mode 600) before running the oauth target:
#     GITHUB_CLIENT_ID=...
#     GITHUB_CLIENT_SECRET=...
# Every other container only learns OAUTH_BASE (https://oauth.DOMAIN) and grants
# a Bearer when the GitHub login's verified primary email matches NOTIFY_EMAIL.

%.done:
	$(eval _SUB      := $(call sub_of,$*))
	$(eval _EMAIL    := $(call email_of,$*))
	$(eval _SUBDOMAIN := $(if $(filter default,$(_SUB)),$(DOMAIN),$(_SUB).$(DOMAIN)))
	@test -n "$(DOMAIN)" || \
	    { echo "Error: DOMAIN not set.  Run make IP__DOMAIN.setupdone first."; exit 1; }
	@test "$(_SUB)" != oauth || test -f /etc/vps-mcp/oauth.env || \
	    { echo "Error: create /etc/vps-mcp/oauth.env (mode 600) with GITHUB_CLIENT_ID and GITHUB_CLIENT_SECRET before making the oauth container."; exit 1; }
	podman run -d \
	    --name     $(_SUB)-web \
	    --hostname $(_SUBDOMAIN) \
	    --network  vpsmcp-net \
	    --systemd  always \
	    --restart  always \
	    --memory   1g \
	    --pids-limit 200 \
	    --cap-drop NET_RAW,NET_ADMIN \
	    --env      SUBDOMAIN=$(_SUBDOMAIN) \
	    --env      MAIL_DOMAIN=$(_SUB).$(DOMAIN) \
	    --env      NOTIFY_EMAIL=$(_EMAIL) \
	    --env      OAUTH_BASE=https://oauth.$(DOMAIN) \
	    $(if $(filter oauth,$(_SUB)),--env-file /etc/vps-mcp/oauth.env,) \
	    $(IMAGE)
	@echo "Letting the proxy refresh its routing table for the new container..."
	@sleep 10
	@echo "Waiting for the proxy to route the HTTP-01 path to $(_SUBDOMAIN)..."
	@for i in $$(seq 60); do \
	    code=$$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 \
	        --resolve $(_SUBDOMAIN):80:$(IP) \
	        http://$(_SUBDOMAIN)/.well-known/acme-challenge/ping 2>/dev/null || true); \
	    if [ "$$code" = "404" ] || [ "$$code" = "200" ]; then \
	        echo "proxy ready (HTTP $$code) after $$i attempt(s)"; break; \
	    fi; \
	    sleep 2; \
	done
	podman exec $(_SUB)-web /usr/local/bin/vps-mcp-init.sh
	@touch $@

# ── list ──────────────────────────────────────────────────────────────────────

list:
	@podman ps --filter "name=-web" --format "table {{.Names}}\t{{.Status}}"

# ── MCP app update ─────────────────────────────────────────────────────────────
# The MCP app (a Go binary built from container/mcp) is baked into the image and copied
# into each container's writable layer at build time. Updating therefore has two
# independent scopes, and a full rollout needs BOTH:
#
#   make image          rebuilds the image  → ONLY containers created afterwards.
#   make mcpupdate       patches every already-running container IN PLACE.
#   make <sub>.mcpupdate patches one running container (e.g. make alice.mcpupdate).
#
# In-place is used (not recreate) because each container holds persistent state
# in its writable layer — the Bearer token hash (/etc/mcp-server), the deploy
# owner binding, certbot certificates, and /var/www/html — which a recreate from
# a new image would discard. The binary is built on the host with `go` (the
# same toolchain install-binaries uses) and swapped in; the Bearer hash is kept,
# so connected Claude clients continue without logging in again.
#
# When upgrading the broker and content containers together, update the oauth
# container first (make oauth.mcpupdate) so /mcp/resolve returns owner_id before
# the others try to bind it.

# Opt-in: run mcpstage daily (vps-mcp-mcpstage.timer) from THIS checkout, so a
# golang update reaches each container at its next mcp-server start (the
# weekly reboot at the latest) without anyone running make. Never pulls.
autostage:
	sed 's|__DIR__|$(CURDIR)|' host/systemd/vps-mcp-mcpstage.service > /etc/systemd/system/vps-mcp-mcpstage.service
	install -m 644 host/systemd/vps-mcp-mcpstage.timer /etc/systemd/system/
	systemctl daemon-reload
	systemctl enable --now vps-mcp-mcpstage.timer
	@printf "autostage: daily stage check from $(CURDIR) enabled (systemctl list-timers vps-mcp-mcpstage.timer).\n"

# Stage a new build in every running container (no restart; adopted at each
# container's next mcp-server start, at the weekly reboot at the latest).
mcpstage:
	@set -e; \
	cs="$$(podman ps --filter name=-web --format '{{.Names}}')"; \
	test -n "$$cs" || { echo "No running -web containers found."; exit 0; }; \
	for c in $$cs; do \
	    $(MAKE) --no-print-directory $${c%-web}.mcpstage; \
	done

mcpupdate:
	@set -e; \
	cs="$$(podman ps --filter name=-web --format '{{.Names}}')"; \
	test -n "$$cs" || { echo "No running -web containers found."; exit 0; }; \
	for c in $$cs; do \
	    $(MAKE) --no-print-directory $${c%-web}.mcpupdate; \
	done

# ── check installed files vs this checkout ───────────────────────────────────
# Reports OK / DIFFER / MISSING for every host-side file the Makefile installs,
# plus the image-baked MCP app if podman + the image are present. Replays
# template substitutions (DOMAIN, BIND paths, proxy UIDs) so the comparison is
# meaningful. Especially useful for configs no update target refreshes — proxy
# units, nftables, opendkim, BIND — so a `git pull` doesn't silently leave the
# live host on an old copy. Then, for every running <name>-web container, diffs
# the baked nginx/systemd/init files (which `mcpupdate` never refreshes) and
# runs `nginx -t` inside the container to catch a config it cannot load.
#
#   check              summary (status line per file; nginx diffs still shown)
#   checkall           verbose (full diff for every differing file)
#   <stem>.check       verbose check of one container (<stem>-web), host skipped
# Read-only health/security report (versions, settings and counts only).
hostcheck:
	@bash scripts/host-check.sh

# Bring an installed host up to date with this checkout, in place:
#   updatehost   install-binaries + install-services + image + autostage
#                (host binaries, systemd units / nftables / postfix policy,
#                 and the image used for containers created from now on)
#   updateall    updatehost + mcpupdate (also every running MCP container)
# All steps are idempotent; running containers keep serving throughout (the
# proxies' listening sockets are held by systemd, mcpupdate keeps the Bearer
# hash). Files these targets install are overwritten with the repo version,
# so local edits to them are lost — `make check` first shows any drift.
updatehost: install-binaries install-services image autostage

updateall: updatehost
	$(MAKE) --no-print-directory mcpupdate

# ── zone serial ───────────────────────────────────────────────────────────────
# A secondary transfers the zone only when its serial goes up. zonecheck
# compares this host's zone with the secondaries'; zonebump raises the serial
# (above the secondaries' too) and reloads, without changing the contents.
ZONE_FILE = $(firstword $(wildcard /var/named/$(DOMAIN).zone /etc/bind/zones/$(DOMAIN).zone))

zonecheck:
	@test -n "$(ZONE_FILE)" || { echo "Error: no zone file for '$(DOMAIN)'"; exit 1; }
	@sh scripts/zone-tool.sh check $(DOMAIN) $(ZONE_FILE)

zonebump:
	@test -n "$(ZONE_FILE)" || { echo "Error: no zone file for '$(DOMAIN)'"; exit 1; }
	sh scripts/zone-tool.sh bump $(DOMAIN) $(ZONE_FILE)

check:
	@sh scripts/check-installed.sh

checkall:
	@VERBOSE=1 sh scripts/check-installed.sh

# Verbose check of a single running container. Stem is the subdomain label:
#   make alice.check    → alice-web
#   make oauth.check    → oauth-web
#   make default.check  → default-web
%.check:
	@VERBOSE=1 sh scripts/check-installed.sh $*-web

# Stage a new MCP server build in one running container (stem -> <stem>-web).
# Builds on the host and places the binary in the container's inbox
# (/var/lib/vps-mcp/incoming); the container adopts it itself at its next
# mcp-server start (vps-mcp-adopt.sh, run by the unit's ExecStartPre), i.e. at
# the host's weekly reboot at the latest. The running server is not touched.
# The first stage into a container created from an older image also installs
# the adopt script and the unit that runs it (a daemon-reload, no restart).
%.mcpstage:
	@set -e; \
	c="$*-web"; \
	podman container exists $$c || { echo "Error: container $$c not found."; exit 1; }; \
	bin=$$(mktemp); trap 'rm -f "$$bin"' EXIT; \
	: 'Build BEFORE touching the container, so a compile error changes nothing.'; \
	(cd container/mcp && HOME=$${HOME:-/root} CGO_ENABLED=0 go build -trimpath -buildvcs=false -ldflags="-s -w -X main.sourceHash=$$(sha256sum main.go | cut -c1-12)" -o "$$bin" .); \
	new=$$("$$bin" -version | sed 's/^vps-mcp //'); \
	podman exec $$c mkdir -p /var/lib/vps-mcp/incoming /usr/local/libexec; \
	podman cp container/systemd/vps-mcp-adopt.sh $$c:/usr/local/libexec/vps-mcp-adopt.sh; \
	podman exec $$c chmod 755 /usr/local/libexec/vps-mcp-adopt.sh; \
	if ! podman exec $$c cmp -s /etc/systemd/system/mcp-server.service - < container/systemd/mcp-server.service; then \
	    podman cp container/systemd/mcp-server.service $$c:/etc/systemd/system/mcp-server.service; \
	    podman exec $$c systemctl daemon-reload; \
	fi; \
	: 'Compare identities; never run the live binary (pre -version builds would serve).'; \
	cur=$$(podman exec $$c cat /opt/mcp/vps-mcp.ident 2>/dev/null || true); \
	stg=$$(podman exec $$c timeout 10 /var/lib/vps-mcp/incoming/vps-mcp -version 2>/dev/null | sed -n 's/^vps-mcp //p' || true); \
	if [ "$$new" = "$$cur" ]; then \
	    podman exec $$c rm -f /var/lib/vps-mcp/incoming/vps-mcp /var/lib/vps-mcp/incoming/main.go; \
	    echo "    $$c: up to date ($$new)"; \
	elif [ "$$new" = "$$stg" ]; then \
	    echo "    $$c: already staged ($$new)"; \
	else \
	    podman cp container/mcp/main.go $$c:/var/lib/vps-mcp/incoming/main.go; \
	    podman cp "$$bin" $$c:/var/lib/vps-mcp/incoming/vps-mcp.tmp; \
	    podman exec $$c sh -c 'chmod 755 /var/lib/vps-mcp/incoming/vps-mcp.tmp && mv -f /var/lib/vps-mcp/incoming/vps-mcp.tmp /var/lib/vps-mcp/incoming/vps-mcp'; \
	    echo "    $$c: staged $$new (running: $${cur:-unidentified}; adopted at the next mcp-server start)"; \
	fi

# Update one running container now: stage, then restart mcp-server so it
# adopts the staged binary immediately (vps-mcp-adopt.sh logs the change in
# the container's journal; this target logs why it restarted). Also drops
# Node.js-era leftovers. The Bearer hash in /etc/mcp-server is untouched, so
# connected clients need no new login.
%.mcpupdate: %.mcpstage
	@set -e; \
	c="$*-web"; \
	podman exec $$c sh -c 'cd /opt/mcp && rm -rf index.mjs package.json package-lock.json node_modules; \
	    rm -f /etc/systemd/system/mcp-server.service.d/go.conf; systemctl daemon-reload'; \
	podman exec $$c logger -t vps-mcp-update "host maintenance: restarting mcp-server to adopt the staged MCP server binary; run by 'make $(VPS_MCP_GOAL)' on the host"; \
	podman exec $$c systemctl restart mcp-server; \
	sh scripts/ensure-tools.sh $$c; \
	echo "    $$c updated"
