#!/usr/bin/env bash
set -u
echo '=== PACOTES INSTALADOS ==='
dpkg-query -W -f='${binary:Package} ${Status}\n' 2>/dev/null | grep -Ei '^(zabbix|apache2|nginx|php[0-9.-]*|libapache2-mod-php|mariadb|mysql|postgresql|sqlite3)' | grep 'install ok installed' || echo 'OK: nenhum pacote da lista encontrado.'
echo
echo '=== SERVICOS ATIVOS ==='
systemctl list-units --type=service --state=running --no-legend 2>/dev/null | grep -Ei 'zabbix|apache2|httpd|nginx|php.*fpm|mysql|mariadb|postgresql' || echo 'OK: nenhum serviço correspondente ativo.'
echo
echo '=== UNITS HABILITADAS ==='
systemctl list-unit-files --type=service --no-legend 2>/dev/null | grep -Ei 'zabbix|apache2|httpd|nginx|php.*fpm|mysql|mariadb|postgresql' || echo 'OK: nenhuma unit correspondente registrada.'
echo
echo '=== PROCESSOS (excluindo esta verificacao) ==='
ps -eo pid,comm,args | grep -Ei '[z]abbix_server|[z]abbix_proxy|[z]abbix_agent|[a]pache2|[h]ttpd|[n]ginx|[p]hp-fpm|[m]ysqld|[m]ariadbd|[p]ostgres' || echo 'OK: nenhum processo correspondente encontrado.'
echo
echo '=== DIRETORIOS ==='
for p in /etc/zabbix /usr/share/zabbix /usr/share/zabbix-sql-scripts /var/lib/zabbix /var/log/zabbix /var/lib/mysql /var/lib/postgresql /var/lib/pgsql /etc/apache2 /etc/nginx /etc/php /etc/mysql /etc/postgresql; do [ ! -e "$p" ] || echo "RESIDUO: $p"; done
echo
echo '=== PORTAS ==='
ss -lntup 2>/dev/null | grep -E ':(80|443|10050|10051|3306|5432)\b' || echo 'OK: nenhuma porta usual em escuta.'
