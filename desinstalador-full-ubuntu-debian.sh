#!/usr/bin/env bash
# Desinstalacao FULL para Ubuntu/Debian. Destrutiva e irreversivel.
set -Eeuo pipefail
umask 077
[[ $EUID -eq 0 ]] || { echo 'Execute com sudo.' >&2; exit 1; }
[[ -r /etc/os-release ]] || { echo 'Sistema nao identificado.' >&2; exit 1; }
. /etc/os-release
case "$ID" in ubuntu|debian|raspbian|linuxmint) ;; *) echo "Distribuicao nao suportada: $ID" >&2; exit 1;; esac
echo 'ATENCAO: remove Zabbix, Apache, Nginx, PHP, MySQL/MariaDB, PostgreSQL e TODOS os dados locais desses bancos.'
read -r -p 'Digite APAGAR TUDO para confirmar: ' CONF
[[ "$CONF" == 'APAGAR TUDO' ]] || { echo 'Cancelado.'; exit 1; }
LOG="/root/desinstalacao-full-$(date +%Y%m%d-%H%M%S).log"
exec > >(tee -a "$LOG") 2>&1
export DEBIAN_FRONTEND=noninteractive
echo '[1/7] Parando servicos...'
for s in zabbix-server zabbix-proxy zabbix-agent zabbix-agent2 apache2 nginx mariadb mysql postgresql; do systemctl disable --now "$s" 2>/dev/null || true; done
echo '[2/7] Removendo pacotes...'
apt-get purge -y 'zabbix*' 'apache2*' 'nginx*' 'php*' 'libapache2-mod-php*' 'mariadb*' 'mysql*' 'postgresql*' sqlite3 || true
echo '[3/7] Limpando dependencias e cache...'
apt-get autoremove --purge -y || true
apt-get autoclean -y || true
apt-get clean || true
echo '[4/7] Removendo repositorios e chaves Zabbix...'
rm -f /etc/apt/sources.list.d/*zabbix* /etc/apt/preferences.d/*zabbix* /usr/share/keyrings/*zabbix* /etc/apt/trusted.gpg.d/*zabbix*
echo '[5/7] Removendo configuracoes e dados locais...'
for p in /etc/zabbix /usr/share/zabbix /usr/share/zabbix-sql-scripts /var/lib/zabbix /var/log/zabbix /var/log/zabbix-instalacao.log /run/zabbix /etc/apache2 /etc/nginx /var/lib/nginx /var/log/nginx /etc/php /var/lib/php /var/log/php /etc/mysql /etc/my.cnf /etc/my.cnf.d /var/lib/mysql /var/log/mysql /var/log/mariadb /run/mysqld /etc/postgresql /etc/postgresql-common /var/lib/postgresql /var/lib/pgsql /var/log/postgresql /run/postgresql; do if [[ -e "$p" || -L "$p" ]]; then echo "Removendo $p"; rm -rf --one-file-system -- "$p" || echo "FALHA ao remover: $p"; fi; done
echo '[6/7] Removendo contas de servico remanescentes...'
for u in zabbix mysql mariadb postgres; do id "$u" >/dev/null 2>&1 && userdel "$u" 2>/dev/null || true; done
for g in zabbix mysql mariadb postgres; do getent group "$g" >/dev/null 2>&1 && groupdel "$g" 2>/dev/null || true; done
systemctl daemon-reload || true
systemctl reset-failed || true
echo '[7/7] Varredura final...'
echo '--- Pacotes instalados ---'
dpkg-query -W -f='${binary:Package} ${Status}\n' 2>/dev/null | grep -Ei '^(zabbix|apache2|nginx|php[0-9.-]*|libapache2-mod-php|mariadb|mysql|postgresql|sqlite3)' | grep 'install ok installed' || echo 'Nenhum pacote correspondente instalado.'
echo '--- Servicos ativos ---'
systemctl list-units --type=service --state=running --no-legend 2>/dev/null | grep -Ei 'zabbix|apache2|nginx|php.*fpm|mysql|mariadb|postgresql' || echo 'Nenhum servico correspondente ativo.'
echo '--- Units registradas ---'
systemctl list-unit-files --type=service --no-legend 2>/dev/null | grep -Ei 'zabbix|apache2|nginx|php.*fpm|mysql|mariadb|postgresql' || echo 'Nenhuma unit correspondente encontrada.'
echo '--- Processos ---'
ps -eo pid,comm,args | grep -Ei '[z]abbix_server|[z]abbix_proxy|[z]abbix_agent|[a]pache2|[n]ginx|[p]hp-fpm|[m]ysqld|[m]ariadbd|[p]ostgres' || echo 'Nenhum processo correspondente encontrado.'
echo '--- Diretorios residuais ---'
for p in /etc/zabbix /usr/share/zabbix /var/lib/zabbix /var/lib/mysql /var/lib/postgresql /var/lib/pgsql /etc/apache2 /etc/nginx /etc/php /etc/mysql /etc/postgresql; do [[ ! -e "$p" ]] || echo "RESIDUO: $p"; done
echo '--- Portas usuais ---'
ss -lntup 2>/dev/null | grep -E ':(80|443|10050|10051|3306|5432)\b' || echo 'Nenhuma porta usual em escuta.'
echo "Fim: $(date -Is)"
echo "Relatorio: $LOG"
echo 'A revisao dos residuos e dos pacotes acima e obrigatoria; o script nao garante remover componentes compartilhados ou instalados fora do APT.'
