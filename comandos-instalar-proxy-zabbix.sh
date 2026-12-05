#!/usr/bin/env bash
# Download e execução do instalador do Zabbix Proxy 7.0 com MariaDB.

set -euo pipefail

ARQUIVO="/tmp/instalador-proxy-zabbix.sh"
URL="https://raw.githubusercontent.com/afonsohenriqueb/Zabbix-8-LTS/refs/heads/main/instalador-proxy-zabbix.sh"

wget -q "$URL" -O "$ARQUIVO"
chmod 700 "$ARQUIVO"
sudo bash "$ARQUIVO"
