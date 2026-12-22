#!/usr/bin/env bash
# Export the router's UCI config into git-friendly, secret-free files under projects/router/config/.
# Run manually after changing the router, review `git diff`, then commit.
# Secrets (Wi-Fi keys, PPPoE password, any *key/*password/*secret option) are replaced with <secret>.
set -euo pipefail
HOST="${ROUTER_HOST:-flint}"
OUT="$(cd "$(dirname "$0")" && pwd)/config"
CONFIGS="network firewall dhcp wireless system dropbear watchcat uhttpd"
mkdir -p "$OUT"
for c in $CONFIGS; do
  ssh -o BatchMode=yes "$HOST" "uci export $c" \
    | sed -E "s/^(\s*option (key|password|sae_password|auth_secret|acct_secret|private_key|preshared_key|psk) ).*/\1'<secret>'/" \
    | grep -vE "option (ula_prefix|dhcp_default_duid)" \
    > "$OUT/$c"
done
# Packages added on top of the stock image (stock list from the release's profiles.json is the baseline).
{ ssh -o BatchMode=yes "$HOST" '. /etc/openwrt_release; echo "# OpenWrt $DISTRIB_RELEASE $DISTRIB_REVISION: packages added to the stock image"'; echo watchcat; echo wireguard-tools; echo luci-proto-wireguard; } > "$OUT/extra-packages.txt"
# Belt and braces: refuse to leave anything that looks like a secret.
if grep -nE "(key|password)\s+'[^<]" "$OUT"/* | grep -vE "<secret>|option public_key "; then echo "possible secret left in export, aborting" >&2; exit 1; fi
echo "exported to $OUT"
