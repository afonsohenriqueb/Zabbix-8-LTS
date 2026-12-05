#!/usr/bin/env bash
# Atalho para instalar o Zabbix Proxy com detecção automática do Linux.
# O instalador principal escolhe o repositório, pacotes e serviços compatíveis.

set -euo pipefail
umask 077

[[ $EUID -eq 0 ]] || { echo "ERRO: execute como root ou com sudo." >&2; exit 1; }

DIR_SCRIPT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
INSTALADOR="${DIR_SCRIPT}/instalador-zabbix-universal.sh"
ARQUIVO_TEMPORARIO=""

if [[ ! -f "$INSTALADOR" ]]; then
    INSTALADOR=$(mktemp /tmp/instalador-zabbix-universal.XXXXXX.sh)
    ARQUIVO_TEMPORARIO=$INSTALADOR
    trap '[[ -z "$ARQUIVO_TEMPORARIO" ]] || rm -f -- "$ARQUIVO_TEMPORARIO"' EXIT
    URL="https://raw.githubusercontent.com/afonsohenriqueb/zabbix-instalacao-automatica-ptbr.sh/refs/heads/main/instalador-zabbix-universal.sh"
    if command -v curl >/dev/null 2>&1; then
        curl --fail --location --silent --show-error "$URL" -o "$INSTALADOR"
    elif command -v wget >/dev/null 2>&1; then
        wget -q "$URL" -O "$INSTALADOR"
    else
        echo "ERRO: instale curl ou wget para baixar o instalador universal." >&2
        exit 1
    fi
fi

ARGUMENTOS=(--tipo proxy)
[[ -z "${ZABBIX_VERSAO:-}" ]] || ARGUMENTOS+=(--versao "$ZABBIX_VERSAO")
[[ -z "${ZABBIX_BANCO:-}" ]] || ARGUMENTOS+=(--banco "$ZABBIX_BANCO")

bash "$INSTALADOR" "${ARGUMENTOS[@]}"
