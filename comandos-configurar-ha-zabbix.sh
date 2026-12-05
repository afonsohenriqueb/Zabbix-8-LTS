#!/usr/bin/env bash
# Download e execução da configuração de Alta Disponibilidade do Zabbix.

set -euo pipefail

ARQUIVO="/tmp/configurar-alta-disponibilidade-zabbix.sh"
URL="https://raw.githubusercontent.com/afonsohenriqueb/zabbix-instalacao-automatica-ptbr.sh/refs/heads/main/configurar-alta-disponibilidade-zabbix.sh"

wget -q "$URL" -O "$ARQUIVO"
chmod 700 "$ARQUIVO"
sudo bash "$ARQUIVO"
