#!/usr/bin/env bash
# Configura este Zabbix Server como nó do modo de Alta Disponibilidade oficial.
# O Zabbix HA usa o banco de dados compartilhado; não é necessário instalar ETCD.

set -euo pipefail
umask 077

VERMELHO='\033[0;31m'
VERDE='\033[0;32m'
AMARELO='\033[0;33m'
CIANO='\033[0;36m'
SEM_COR='\033[0m'

erro() {
    echo -e "${VERMELHO}[ERRO]${SEM_COR} $*" >&2
    exit 1
}

com_progresso() {
    local mensagem=$1
    shift
    "$@" >/var/log/zabbix-ha-comando.log 2>&1 &
    local pid=$!
    local fase=0
    local marcador

    while kill -0 "$pid" 2>/dev/null; do
        case "$fase" in
            0) marcador="." ; fase=1 ;;
            1) marcador=".." ; fase=2 ;;
            2) marcador="..." ; fase=3 ;;
            *) marcador="" ; fase=0 ;;
        esac
        printf "\r${CIANO}%s${SEM_COR} %s" "$marcador" "$mensagem"
        sleep 0.15
    done
    local status=0
    wait "$pid" || status=$?
    if [[ $status -eq 0 ]]; then
        printf "\r${VERDE}✓${SEM_COR} %s concluído.\n" "$mensagem"
    else
        printf "\r${VERMELHO}✗${SEM_COR} %s falhou.\n" "$mensagem"
        tail -n 20 /var/log/zabbix-ha-comando.log >&2
        return "$status"
    fi
}

[[ $EUID -eq 0 ]] || erro "Execute como root ou com sudo."
command -v systemctl >/dev/null || erro "O sistema não possui systemd."
[[ -r /etc/os-release ]] || erro "Não foi possível identificar a distribuição Linux."
. /etc/os-release

ZABBIX_CONF=${ZABBIX_SERVER_CONF:-}
if [[ -z "$ZABBIX_CONF" ]]; then
    for arquivo in /etc/zabbix/zabbix_server.conf /usr/local/etc/zabbix_server.conf \
        /usr/local/etc/zabbix/zabbix_server.conf; do
        if [[ -f "$arquivo" ]]; then
            ZABBIX_CONF=$arquivo
            break
        fi
    done
fi
[[ -n "$ZABBIX_CONF" && -f "$ZABBIX_CONF" ]] ||
    erro "Configuração do Zabbix Server não localizada. Defina ZABBIX_SERVER_CONF."
command -v zabbix_server >/dev/null || erro "Zabbix Server não está instalado."
systemctl list-unit-files zabbix-server.service --no-legend | grep -q '^zabbix-server.service' ||
    erro "O serviço systemd zabbix-server não foi encontrado."

clear
echo -e "${CIANO}============================================================${SEM_COR}"
echo -e "Sistema detectado: ${PRETTY_NAME:-$ID $VERSION_ID}"
echo -e "Versão Zabbix: $(zabbix_server -V 2>/dev/null | head -n 1)"
echo -e "Configuração: ${ZABBIX_CONF}"
echo
echo -e "${CIANO}      CONFIGURAÇÃO DE ALTA DISPONIBILIDADE DO ZABBIX       ${SEM_COR}"
echo -e "${CIANO}============================================================${SEM_COR}"

IP_SERVIDOR=$(hostname -I | awk '{print $1}')
[[ -n "$IP_SERVIDOR" ]] || erro "Não foi possível detectar o IP deste servidor."

read -rp "Nome exclusivo deste nó [zabbix-$(hostname -s)]: " NOME_NO
NOME_NO=${NOME_NO:-"zabbix-$(hostname -s)"}

read -rp "IP ou endereço usado pelos nós HA [$IP_SERVIDOR]: " ENDERECO_NO
ENDERECO_NO=${ENDERECO_NO:-"$IP_SERVIDOR"}

read -rp "Porta do Zabbix Server [10051]: " PORTA_NO
PORTA_NO=${PORTA_NO:-10051}

[[ "$NOME_NO" =~ ^[A-Za-z0-9._-]+$ ]] || erro "O nome do nó contém caracteres inválidos."
[[ "$ENDERECO_NO" =~ ^[A-Za-z0-9._-]+$ || "$ENDERECO_NO" =~ ^\[[A-Fa-f0-9:]+\]$ ]] ||
    erro "Informe um nome DNS, IPv4 ou IPv6 entre colchetes."
[[ "$PORTA_NO" =~ ^[0-9]+$ ]] || erro "A porta informada é inválida."
(( 10#$PORTA_NO >= 1 && 10#$PORTA_NO <= 65535 )) || erro "A porta deve estar entre 1 e 65535."
PORTA_NO=$((10#$PORTA_NO))

echo
echo -e "${AMARELO}Este script alterará:${SEM_COR}"
echo "  $ZABBIX_CONF"
echo "  HANodeName=$NOME_NO"
echo "  NodeAddress=$ENDERECO_NO:$PORTA_NO"

read -rp "Deseja continuar? (s/N): " CONFIRMAR
[[ "${CONFIRMAR,,}" == "s" ]] || exit 0

# Preserve uma cópia antes de substituir parâmetros antigos.
cp -a "$ZABBIX_CONF" "${ZABBIX_CONF}.backup-$(date +%Y%m%d-%H%M%S)"

sed -i '/^HANodeName=/d; /^NodeAddress=/d' "$ZABBIX_CONF"
cat >> "$ZABBIX_CONF" <<EOF

# Configuração de Alta Disponibilidade do Zabbix.
HANodeName=$NOME_NO
NodeAddress=$ENDERECO_NO:$PORTA_NO
EOF

chown zabbix:zabbix "$ZABBIX_CONF"
chmod 640 "$ZABBIX_CONF"

com_progresso "Reiniciando o Zabbix Server" systemctl restart zabbix-server
sleep 3

if systemctl is-active --quiet zabbix-server; then
    echo -e "\n${VERDE}✅ Nó HA configurado e Zabbix Server iniciado.${SEM_COR}"
else
    erro "O Zabbix Server não ficou ativo. Consulte: journalctl -u zabbix-server -n 50"
fi

echo -e "\n${AMARELO}Próximos passos:${SEM_COR}"
echo "1. Configure os demais servidores com nomes únicos."
echo "2. Todos devem usar o mesmo banco de dados Zabbix."
echo "3. Verifique os nós em Administration > System information > High availability."
echo "4. Confira o status pelo terminal:"
echo "   zabbix_server -R ha_status"
