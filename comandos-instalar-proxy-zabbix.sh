#!/usr/bin/env bash
# Download e execução do instalador do Zabbix Proxy 7.0 com MariaDB.

set -euo pipefail

ARQUIVO="/tmp/instalador-proxy-zabbix.sh"
URL="https://raw.githubusercontent.com/afonsohenriqueb/zabbix-instalacao-automatica-ptbr.sh/refs/heads/main/instalador-proxy-zabbix.sh"

wget -q "$URL" -O "$ARQUIVO"
chmod 700 "$ARQUIVO"
sudo bash "$ARQUIVO"
