# uar-guard moved to https://github.com/paijp/uar-guard (see README.md).
# Only cleanup of the old bpftrace version is left here.

LIB := /usr/local/lib/uar-guard

.DEFAULT_GOAL := help
.PHONY: help clean-old uninstall

help:
	@printf "uar-guard moved to https://github.com/paijp/uar-guard (see README.md)\n\n"
	@printf "  make clean-old   Remove the old bpftrace script after moving to the new version\n"
	@printf "  make uninstall   Stop the guard and remove it entirely (old or new)\n"

clean-old:
	rm -f $(LIB)/uar-guard.bt

uninstall:
	-systemctl disable --now uar-guard.service
	rm -f /etc/systemd/system/uar-guard.service /etc/systemd/system/uar-guard-down.service
	rm -f /etc/uar-guard.conf /run/uar-guard.lastmail /run/uar-guard.lastmail.down /run/uar-guard.ready
	rm -rf $(LIB)
	systemctl daemon-reload
