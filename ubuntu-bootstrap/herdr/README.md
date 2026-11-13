# Herdr

Sets up [Herdr](https://herdr.dev) (`hc`/`herdr-core`) for `$PRIMARY_USER` (alan): a small
background server that keeps terminals and coding agents (including Claude Code) running
across disconnects, reachable from a phone or desktop app over plain SSH. Run as root, after
this repo is cloned to its final location:

```
sudo ./install.sh
```

or run the numbered scripts individually (`00-host.sh` as root, `01-core.sh` as
`$PRIMARY_USER`) -- both idempotent on their own.

## What this does

- `00-host.sh`: enables login lingering for `$PRIMARY_USER` (`loginctl enable-linger`), so
  their systemd `--user` instance starts at boot and stays up with nobody logged in -- not
  just "survives an existing session logging out".
- `01-core.sh`: installs `herdr-core` into `~/.local/bin` (official installer,
  `releases.herdr.dev/core/install.sh` -- user-level only, no root, no apt; the script
  checksum-verifies its own download against the upstream release manifest), then installs
  and enables a systemd `--user` unit (`~/.config/systemd/user/herdr-core.service`,
  `Restart=on-failure`) so it's already running and waiting, not just lazily spawned on the
  first `hc` invocation.

Both pieces together mean: reboot the box, and a Herdr app can connect immediately -- nothing
to start by hand first.

## What this does NOT cover

- **Pairing a specific phone or desktop app.** Install the Herdr app itself (Play Store/App
  Store, or `irm https://releases.herdr.dev/app/install.ps1 | iex` on Windows,
  `releases.herdr.dev/app/install.sh` on Linux/macOS) and point it at this host over SSH as
  `$PRIMARY_USER`. It uses your normal OpenSSH setup (key in `~/.ssh/authorized_keys` on this
  box, matching private key on the client) -- no password auth is offered here
  (`PasswordAuthentication no`), so a new client needs a key added, not a password.
- **Tailscale.** Deferred (2026-11-13) -- for now, connect over the LAN (hostname/IP of this
  box; `tailscale status` shows the Tailscale IP/MagicDNS name for later, once that's set up
  for real).
- **A second `herdr-core` under the `hermes` account**, if direct terminal access to Hermes's
  own session (rather than its Telegram approval prompts) is ever wanted. Same install, run as
  `hermes` instead -- not done, since it means a new SSH-reachable account and wasn't asked
  for explicitly (see `ubuntu-bootstrap/hermes/README.md` for why that kind of access is
  always an explicit, deliberate call on this box).

## Known gaps (accepted, not bugs)

- The installer is a `curl | sh` from `releases.herdr.dev`. Trust boundary is the same as
  Tailscale's own installer (`05-tailscale.sh`) already uses -- the script verifies its
  download's sha256 against a signed manifest, but the manifest/install script itself is
  fetched over plain HTTPS with no separate signature check.
- Hardcoded to `$PRIMARY_USER` (alan). A second account needs its own `01-core.sh` run (see
  above).
