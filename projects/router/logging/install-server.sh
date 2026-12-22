#!/usr/bin/env bash
# Server side of router logging: rsyslog receiver, log folder, rotation, ufw. Run as root. Idempotent.
set -euo pipefail
cd "$(dirname "$0")"
install -d -o syslog -g adm -m 0750 /var/log/router
install -m 0644 rsyslog-router.conf /etc/rsyslog.d/10-router.conf
install -m 0644 logrotate-router /etc/logrotate.d/router-logs
chown syslog:adm /var/log/router/*.log 2>/dev/null || true; chmod 0640 /var/log/router/*.log 2>/dev/null || true
rsyslogd -N1 -f /etc/rsyslog.conf
systemctl restart rsyslog
ufw allow from 192.168.1.254 to any port 514 proto tcp comment 'router syslog'
echo "server side done"
