#!/usr/bin/env bash
# Baixa o webhook oficial do Telegram compatível com Zabbix 8.0 LTS.

set -Eeuo pipefail

readonly URL="https://git.zabbix.com/projects/ZBX/repos/zabbix/raw/templates/media/telegram/media_telegram.yaml?at=release/8.0"

if (($# > 1)); then
    echo "Uso: $0 [diretório-de-destino]" >&2
    exit 2
fi

if ! command -v curl >/dev/null 2>&1; then
    echo "ERRO: instale o curl para baixar o webhook oficial." >&2
    exit 1
fi

diretorio=${1:-.}
mkdir -p -- "$diretorio"
diretorio=$(cd -- "$diretorio" && pwd -P)
arquivo="$diretorio/media_telegram_zabbix_8.0.yaml"

if [[ -e "$arquivo" ]]; then
    echo "ERRO: o arquivo já existe e não será sobrescrito: $arquivo" >&2
    exit 1
fi

temporario=$(mktemp)
trap 'rm -f -- "$temporario"' EXIT

curl --fail --location --silent --show-error --retry 3 \
    --connect-timeout 15 --max-time 120 --proto '=https' --proto-redir '=https' \
    "$URL" -o "$temporario"

if ! grep -Fq "version: '8.0'" "$temporario" \
    || ! grep -Fq 'name: Telegram' "$temporario" \
    || ! grep -Fq 'type: WEBHOOK' "$temporario"; then
    echo "ERRO: o arquivo baixado não parece ser o webhook oficial do Zabbix 8.0." >&2
    exit 1
fi

mv -- "$temporario" "$arquivo"
trap - EXIT

echo "Webhook oficial baixado: $arquivo"
echo "Importe esse arquivo em Alertas > Tipos de mídia no frontend do Zabbix."
