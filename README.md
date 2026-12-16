# vps-mcp

Build a Claude.ai MCP server on a Sakura VPS, giving Claude control over the host.

This repository hosts **four editions** of the project. Pick the one that matches how
you want to deploy and operate:

| Edition | Directory | Summary |
|---|---|---|
| **Startup script** | [`startupscript/`](startupscript/README.md) | Single-host edition deployed via Sakura's "My Scripts" startup script — a single condensed file (subject to the ~10,000-character My-Scripts limit). Easiest to bootstrap with no SSH. |
| **Full** | [`full/`](full/) | Single-host edition as readable, multi-file source (Makefile-based deploy, GitHub OAuth login). New features land here first; because of the character limit, the startup-script edition will not always track it. |
| **Subdomain** | [`subdomain/`](subdomain/README.md) | Multi-tenant edition: a broker plus per-tenant containers served under subdomains. |
| **Multidomain** | [`multidomain/`](multidomain/README.md) | Multi-tenant edition for several domains on one host: one container per full hostname (`test.example.org-web`), one DNS zone per domain. Choose either this or `subdomain/` per server. |

Use-After-Rebirth stopgap (CVE-2026-143204/143466): moved to [paijp/uar-guard](https://github.com/paijp/uar-guard); see [`uar-guard/`](uar-guard/README.md) for why the old version here was not enough.

The `startupscript/` and `full/` editions are two forms of the same single-host design;
the `full/` source is the readable reference, while the startup script is the condensed
artifact you paste into the Sakura control panel. They are expected to diverge over time,
so each edition keeps its own README.

## Security (read before deploying any edition)

These servers provide **root-level shell execution (`exec_command`) via MCP** by design,
to give Claude full control over a disposable VPS.

- **Token leakage = root access leakage.** Treat every credential accordingly.
- **Do not place SSH keys on the server** to reach other hosts — root here means access to
  any private key stored here, and to every server that key can reach.
- If you receive a suspicious token-issuance notification, **discard the server and rebuild
  from scratch** (post-compromise mitigation is meaningless).
- VPS operations via Claude are **at your own risk**: irreversible actions (file deletion,
  config destruction, charge-incurring operations) are possible.

See each edition's README for its full threat model and operational guidance — note that the
**subdomain** edition adds multi-tenant concerns (tenant isolation) that the single-host
editions do not have, so do not apply one edition's assumptions to another.

### Supply chain

The MCP server runs as root. In every edition it is a single Go binary built from one
`main.go` with the Go standard library only — no third-party modules, so there is no
package registry in the update path and nothing to pin or audit beyond the Go toolchain,
which comes from the distribution (`golang`). `make mcpupdate` builds it on the host;
`make image` builds it in a throwaway build stage of the container image.

## License

See [`LICENSE`](LICENSE).
