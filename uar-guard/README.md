# uar-guard

A stopgap against **Use-After-Rebirth** (CVE-2026-143204, CVE-2026-143466), the
Linux kernel TCP/IPv6 use-after-free that lets any local process become root,
without user namespaces. Use it only until your distribution ships a fixed
kernel, then run `make disable`.

It is a bpftrace script run as a systemd service. It does not change the kernel.

| CVE | Pattern watched |
|---|---|
| CVE-2026-143204 | `connect()`+`connect(AF_UNSPEC)`+`listen()`, and `listen()`+`shutdown()`+`connect()`: a TCP socket reused across listener and connected roles |
| CVE-2026-143466 | `setsockopt(SOL_IPV6, IPV6_ADDRFORM)` |

Ordinary servers and clients do neither, so false hits should be rare; start in
watch mode to confirm that on your host.

## Use (as root on the host)

```
git pull
make -C uar-guard watch     # log only; check `make -C uar-guard log` for a day
make -C uar-guard enable    # log and SIGKILL the process (host root is only logged)
make -C uar-guard disable   # once the fixed kernel is running
make -C uar-guard status
make -C uar-guard test      # trigger each pattern harmlessly (nobody, host root, container-like root)
```

`make watch` / `make enable` install `bpftrace` (dnf) when it is missing. Hits go
to the journal (`journalctl -u uar-guard`) as `UAR-GUARD seen|killed ...`.

## Limits

- The matching syscall itself still runs; the process is killed on its way back
  to user space, before the later steps an exploit needs. This is a strong
  speed bump, not a fix.
- It protects only while the service runs. An attacker who is already root can
  stop it.
- Tested on Rocky Linux 10.3 (kernel 6.12.0-264.24.1.el10_3) with bpftrace 0.26.
  Other kernels may name or inline the probed functions differently; check that
  the service logs `Attached 7 probes`.
