#!/usr/bin/env bash
# Download e execução do instalador universal do Zabbix Server.

set -euo pipefail

ARQUIVO="/tmp/instalador-zabbix-universal.sh"
URL="https://raw.githubusercontent.com/afonsohenriqueb/zabbix-instalacao-automatica-ptbr.sh/refs/heads/main/instalador-zabbix-universal.sh"

wget -q "$URL" -O "$ARQUIVO"
chmod 700 "$ARQUIVO"
sudo bash "$ARQUIVO"
