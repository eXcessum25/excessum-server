#!/usr/bin/env bash
# Router side of router logging: copy the nft snippets, register them as fw4 includes, send the log to the
# server over TCP. Run as alan (uses `ssh flint`). Idempotent. Take the README's "Safe changes" precautions first.
set -euo pipefail
cd "$(dirname "$0")"
HOST="${ROUTER_HOST:-flint}"
SERVER_IP="${SERVER_IP:-192.168.1.211}"
ssh -o BatchMode=yes "$HOST" 'mkdir -p /etc/firewall-log && rm -f /etc/firewall-log/*.nft'
scp -q -O nft/*.nft "$HOST":/etc/firewall-log/
ssh -o BatchMode=yes "$HOST" "
set -e
grep -qx /etc/firewall-log/ /etc/sysupgrade.conf || echo /etc/firewall-log/ >> /etc/sysupgrade.conf
for s in \$(uci show firewall | sed -n 's/^firewall\.\(fwlog_[a-z_]*\)=include$/\1/p'); do uci delete firewall.\$s; done
for f in /etc/firewall-log/*.nft; do
  chain=\$(basename \$f .nft); s=fwlog_\$chain
  uci set firewall.\$s=include
  uci set firewall.\$s.type=nftables
  uci set firewall.\$s.path=\$f
  case \$chain in
    table_*) uci set firewall.\$s.position=table-append ;;
    forward_lan) uci set firewall.\$s.position=chain-prepend; uci set firewall.\$s.chain=\$chain ;;
    *) uci set firewall.\$s.position=chain-append; uci set firewall.\$s.chain=\$chain ;;
  esac
done
uci commit firewall
fw4 check
/etc/init.d/firewall reload
uci set system.@system[0].log_ip=$SERVER_IP
uci set system.@system[0].log_port=514
uci set system.@system[0].log_proto=tcp
uci commit system
/etc/init.d/log restart
logger -t fwlog-setup 'router logging (re)applied'
"
echo "router side done"
