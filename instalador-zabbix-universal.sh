#!/usr/bin/env bash
# ==============================================================
# Instalador Universal Zabbix (v5.1)
# Versões suportadas pelo menu: 7.0 LTS | 8.0 LTS
# ==============================================================
set -euo pipefail
umask 077

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[0;33m'; CYAN='\033[0;36m'; NC='\033[0m'
INSTALL_LOG="/var/log/zabbix-instalacao.log"

log()  { echo -e "${CYAN}[INFO]${NC} $*"; }
warn() { echo -e "${YELLOW}[AVISO]${NC} $*" >&2; }
erro() { echo -e "${RED}[ERRO]${NC} $*" >&2; exit 1; }

erro_inesperado() {
    local status=$?
    local linha=${BASH_LINENO[0]:-desconhecida}
    trap - ERR
    echo -e "\n${RED}[ERRO]${NC} Instalação interrompida na linha ${linha} (código ${status})." >&2
    echo "Consulte o log: ${INSTALL_LOG}" >&2
    [[ ! -f "$INSTALL_LOG" ]] || tail -n 20 "$INSTALL_LOG" >&2
    exit "$status"
}
trap erro_inesperado ERR

progress_bar() {
    local step=$1 total=$2 message=$3
    local width=40 percent=$(( (step * 100) / total ))
    local filled=$(( (percent * width) / 100 ))
    local empty=$(( width - filled ))
    printf "\n${CYAN}[Etapa %s/%s] %s${NC}\n[" "$step" "$total" "$message"
    printf "%${filled}s" | tr ' ' '#'
    printf "%${empty}s" | tr ' ' '-'
    printf "] %s%%\n\n" "$percent"
}

# Executa uma operação demorada em segundo plano enquanto mostra uma animação.
# Assim o usuário sabe que o instalador continua ativo durante downloads e instalações.
run_with_progress() {
    local message=$1
    shift
    local pid
    local fase=0
    local marcador

    "$@" >"$INSTALL_LOG" 2>&1 &
    pid=$!

    while kill -0 "$pid" 2>/dev/null; do
        case "$fase" in
            0) marcador="." ; fase=1 ;;
            1) marcador=".." ; fase=2 ;;
            2) marcador="..." ; fase=3 ;;
            *) marcador="" ; fase=0 ;;
        esac
        printf "\r${CYAN}%s${NC} %s" "$marcador" "$message"
        sleep 0.12
    done

    local status=0
    wait "$pid" || status=$?
    if [[ $status -eq 0 ]]; then
        printf "\r${GREEN}✓${NC} ${message} concluído.\n"
    else
        printf "\r${RED}✗${NC} ${message} falhou.\n"
        tail -n 20 "$INSTALL_LOG" >&2
        return "$status"
    fi
}

# --------------------------------------------------------------
# 0. Verificações iniciais
# --------------------------------------------------------------
[[ $EUID -ne 0 ]] && erro "Execute como root ou com sudo."
command -v systemctl >/dev/null || erro "Systemd não encontrado."
[[ -f /etc/os-release ]] || erro "Sistema não suportado (sem /etc/os-release)."
[[ -r /proc/meminfo ]] || erro "Não foi possível consultar a memória do sistema."

progress_bar 0 8 "Preparando o ambiente"
log "Iniciando verificação do sistema..."

. /etc/os-release
ORIGINAL_ID=${ID,,}
DISTRO_ID=$ORIGINAL_ID
DISTRO_VER=${VERSION_ID:-0}
DISTRO_LIKE=${ID_LIKE:-}
ARCH=$(uname -m)
REPO_FAMILY=""
REPO_VERSION=""
ZBX_VER=""
WEB_SERVER="nginx"

# Converte codinomes Ubuntu para a versão que o repositório oficial espera.
ubuntu_version_from_codename() {
    case "$1" in
        focal) echo "20.04" ;;
        jammy) echo "22.04" ;;
        noble) echo "24.04" ;;
        *) return 1 ;;
    esac
}

case "$ORIGINAL_ID" in
    ubuntu)
        PKG_MGR="apt"
        REPO_FAMILY="ubuntu"
        case "$DISTRO_VER" in
            *.*.*) REPO_VERSION="${DISTRO_VER%.*}" ;;
            *) REPO_VERSION="$DISTRO_VER" ;;
        esac
        ;;
    debian|raspbian)
        PKG_MGR="apt"
        REPO_FAMILY="debian"
        REPO_VERSION="${DISTRO_VER%%.*}"
        ;;
    rhel|centos|rocky|almalinux|ol|oracle)
        PKG_MGR="dnf"
        REPO_FAMILY="rhel"
        REPO_VERSION="${DISTRO_VER%%.*}"
        ;;
    amzn|amzn2023)
        PKG_MGR="dnf"
        REPO_FAMILY="amazonlinux"
        REPO_VERSION="2023"
        ;;
    opensuse-leap|sles|sled)
        PKG_MGR="zypper"
        REPO_FAMILY="sles"
        REPO_VERSION="${DISTRO_VER%%.*}"
        ;;
    *)
        if [[ "$DISTRO_LIKE" == *ubuntu* ]]; then
            PKG_MGR="apt"
            REPO_FAMILY="ubuntu"
            if [[ -n "${UBUNTU_CODENAME:-}" ]]; then
                REPO_VERSION=$(ubuntu_version_from_codename "$UBUNTU_CODENAME") ||
                    erro "Derivada do Ubuntu detectada, mas codinome não suportado: ${UBUNTU_CODENAME}."
            elif [[ "$ORIGINAL_ID" == "linuxmint" ]]; then
                case "$DISTRO_VER" in
                    20*) REPO_VERSION="20.04" ;;
                    21*) REPO_VERSION="22.04" ;;
                    22*) REPO_VERSION="24.04" ;;
                    *) erro "Linux Mint ${DISTRO_VER} não tem mapeamento seguro para o repositório Zabbix." ;;
                esac
            else
                erro "Derivada do Ubuntu detectada, mas não encontrei UBUNTU_CODENAME. Informe a versão base manualmente ou use Ubuntu."
            fi
            DISTRO_ID="ubuntu"
        elif [[ "$DISTRO_LIKE" == *debian* ]]; then
            PKG_MGR="apt"
            REPO_FAMILY="debian"
            if [[ -n "${DEBIAN_VERSION:-}" ]]; then
                REPO_VERSION="${DEBIAN_VERSION%%.*}"
            else
                REPO_VERSION="${DISTRO_VER%%.*}"
            fi
        elif [[ "$DISTRO_LIKE" == *rhel* || "$DISTRO_LIKE" == *fedora* ]]; then
            PKG_MGR="dnf"
            REPO_FAMILY="rhel"
            REPO_VERSION="${DISTRO_VER%%.*}"
        elif [[ "$DISTRO_LIKE" == *suse* ]]; then
            PKG_MGR="zypper"
            REPO_FAMILY="sles"
            REPO_VERSION="${DISTRO_VER%%.*}"
        else
            erro "Distribuição '${ORIGINAL_ID}' (ID_LIKE='${DISTRO_LIKE}') não suportada."
        fi
        ;;
esac

[[ "$ARCH" == "x86_64" || "$ARCH" == "aarch64" || "$ARCH" == "armv7l" ]] ||
    erro "Arquitetura ${ARCH} não suportada por este instalador."
if [[ "$PKG_MGR" != "apt" && "$ARCH" == "armv7l" ]]; then
    erro "A arquitetura armv7l não está disponível nos repositórios RPM/SUSE deste instalador."
fi
case "$REPO_FAMILY:$REPO_VERSION" in
    ubuntu:20.04|ubuntu:22.04|ubuntu:24.04|debian:11|debian:12|debian:13|rhel:8|rhel:9|rhel:10|amazonlinux:2023|sles:15) ;;
    *) erro "Ainda não há integração validada para ${PRETTY_NAME:-$ORIGINAL_ID $DISTRO_VER}. Consulte os sistemas suportados no README." ;;
esac
command -v "$PKG_MGR" >/dev/null || erro "Gerenciador de pacotes ${PKG_MGR} não está instalado."
if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
    case "$PKG_MGR" in
        apt)
            run_with_progress "Atualizando os repositórios do sistema" apt update -qq
            run_with_progress "Instalando ferramentas para download" apt install -y ca-certificates wget
            ;;
        dnf) run_with_progress "Instalando ferramentas para download" dnf install -y ca-certificates wget ;;
        zypper) run_with_progress "Instalando ferramentas para download" zypper --non-interactive install -y ca-certificates wget ;;
    esac
fi

log "Sistema detectado: ${PRETTY_NAME:-$ORIGINAL_ID $DISTRO_VER}"
log "Família de pacotes: ${PKG_MGR}; repositório Zabbix: ${REPO_FAMILY} ${REPO_VERSION}; arquitetura: ${ARCH}"

# --------------------------------------------------------------
# 1. Opções de instalação
# --------------------------------------------------------------
TIPO_INSTALACAO=""
DB_TYPE=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --tipo)
            [[ $# -ge 2 ]] || erro "Informe um valor para --tipo."
            TIPO_INSTALACAO=$2
            shift 2
            ;;
        --versao)
            [[ $# -ge 2 ]] || erro "Informe um valor para --versao."
            ZBX_VER=$2
            shift 2
            ;;
        --banco)
            [[ $# -ge 2 ]] || erro "Informe um valor para --banco."
            DB_TYPE=$2
            shift 2
            ;;
        --web)
            [[ $# -ge 2 ]] || erro "Informe apache ou nginx para --web."
            WEB_SERVER=${2,,}
            shift 2
            ;;
        --ajuda|-h)
            echo "Uso: $0 [--tipo server|proxy] [--versao 7.0|8.0] [--banco mysql|postgresql|sqlite] [--web apache|nginx]"
            exit 0
            ;;
        *) erro "Parâmetro desconhecido: $1" ;;
    esac
done

clear
echo -e "${CYAN}============================================================${NC}"
echo -e "${CYAN}        INSTALADOR UNIVERSAL ZABBIX (v5.0)                 ${NC}"
echo -e "${CYAN}============================================================${NC}"

if [[ -z "$TIPO_INSTALACAO" ]]; then
    echo -e "\n${YELLOW}O que deseja instalar?${NC}"
    echo "  1) Zabbix Server (banco de dados + frontend)"
    echo "  2) Zabbix Proxy"
    read -rp "Opção [1-2]: " TIPO_INSTALACAO
fi
case "${TIPO_INSTALACAO,,}" in
    1|server) TIPO_INSTALACAO=1 ;;
    2|proxy) TIPO_INSTALACAO=2 ;;
    *) erro "Tipo inválido. Use server ou proxy." ;;
esac

if [[ -z "$ZBX_VER" ]]; then
    echo -e "\n${YELLOW}Versão do Zabbix:${NC}"
    echo "  1) Zabbix 7.0 LTS"
    echo "  2) Zabbix 8.0 LTS"
    read -rp "Opção [1-2]: " VERSAO_OPC
    case "$VERSAO_OPC" in
        1) ZBX_VER="7.0" ;;
        2) ZBX_VER="8.0" ;;
        *) erro "Opção de versão inválida." ;;
    esac
fi
[[ "$ZBX_VER" == "7.0" || "$ZBX_VER" == "8.0" ]] || erro "Versão inválida. Use 7.0 ou 8.0."
[[ "$WEB_SERVER" == "apache" || "$WEB_SERVER" == "nginx" ]] || erro "Servidor web inválido. Use apache ou nginx."
if [[ "$TIPO_INSTALACAO" == "1" && "$WEB_SERVER" == "apache" && "$PKG_MGR" != "apt" ]]; then erro "Apache + PHP-FPM nesta versão está habilitado para Ubuntu/Debian (apt). Use --web nginx nesta distribuição."; fi
if [[ "$REPO_FAMILY" == "sles" && "$ZBX_VER" == "8.0" ]]; then erro "O repositório oficial do Zabbix 8.0 LTS não está publicado para SLES 15. Use Zabbix 7.0 LTS ou uma distribuição suportada."; fi
if [[ "$REPO_FAMILY" == "amazonlinux" && "$ZBX_VER" == "8.0" ]]; then erro "O repositório oficial do Zabbix 8.0 LTS não está publicado para Amazon Linux 2023. Use Zabbix 7.0 LTS."; fi
log "Versão selecionada: Zabbix ${ZBX_VER} LTS"
[[ "$TIPO_INSTALACAO" != "1" ]] || log "Servidor web selecionado: ${WEB_SERVER} + PHP-FPM"

if [[ "$TIPO_INSTALACAO" == "1" ]]; then
    if [[ -z "$DB_TYPE" ]]; then
        echo -e "\n${YELLOW}Banco de dados para o Server:${NC}"
        echo "  1) MySQL / MariaDB"
        echo "  2) PostgreSQL"
        read -rp "Opção [1-2]: " DB_OPC
        case "$DB_OPC" in
            1) DB_TYPE="mysql" ;;
            2) DB_TYPE="postgresql" ;;
            *) erro "Opção de banco inválida." ;;
        esac
    fi
else
    if [[ -z "$DB_TYPE" ]]; then
        echo -e "\n${YELLOW}Banco de dados local do Proxy:${NC}"
        echo "  1) SQLite"
        echo "  2) MySQL / MariaDB"
        echo "  3) PostgreSQL"
        read -rp "Opção [1-3]: " PROXY_DB_OPC
        case "$PROXY_DB_OPC" in
            1) DB_TYPE="sqlite" ;;
            2) DB_TYPE="mysql" ;;
            3) DB_TYPE="postgresql" ;;
            *) erro "Opção de banco inválida." ;;
        esac
    fi
    [[ "$DB_TYPE" == "sqlite" || "$DB_TYPE" == "mysql" || "$DB_TYPE" == "postgresql" ]] ||
        erro "Banco do Proxy inválido."
    read -rp "IP ou DNS do Zabbix Server (sem porta): " PROXY_SERVER
    [[ -n "$PROXY_SERVER" ]] || erro "Informe o endereço do Zabbix Server."
    [[ "$PROXY_SERVER" =~ ^[A-Za-z0-9.-]+$ ]] || erro "Use um nome DNS ou IPv4 válido, sem porta."
fi
if [[ "$TIPO_INSTALACAO" == "1" ]]; then
    [[ "$DB_TYPE" == "mysql" || "$DB_TYPE" == "postgresql" ]] ||
        erro "Banco do Server inválido. Use mysql ou postgresql."
    DB_NAME="zabbix"
    DB_USER="zabbix"
else
    DB_NAME="zabbix_proxy"
    DB_USER="zabbix_proxy"
fi

# Verificação de RAM robusta (independente do idioma do sistema)
TOTAL_RAM=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)
if [[ "$TOTAL_RAM" -lt 1800 && "$TIPO_INSTALACAO" == "1" ]]; then
    warn "RAM insuficiente (${TOTAL_RAM} MB). O Server pode ficar lento."
    read -rp "Continuar mesmo assim? (s/N): " CONT
    [[ "${CONT,,}" != "s" ]] && exit 1
fi
if [[ "$ZBX_VER" == "8.0" && "$TOTAL_RAM" -lt 3800 ]]; then
    warn "Para Zabbix 8.0 LTS recomenda-se ≥4 GB de RAM (6 GB em produção)."
    warn "Seu sistema tem ${TOTAL_RAM} MB. Prosseguindo."
fi

# --------------------------------------------------------------
# 2. Adicionar repositório oficial
# --------------------------------------------------------------
progress_bar 1 8 "Verificações e preparação concluídas"
progress_bar 2 8 "Configurando repositório Zabbix ${ZBX_VER}"

case "$PKG_MGR" in
    apt)
        REL_BASE="https://repo.zabbix.com/zabbix/${ZBX_VER}"
        [[ "$ZBX_VER" != "8.0" ]] || REL_BASE+="/release"
        REL_PKG="zabbix-release_latest_${ZBX_VER}+${REPO_FAMILY}${REPO_VERSION}_all.deb"
        REL_URL="${REL_BASE}/${REPO_FAMILY}/pool/main/z/zabbix-release/${REL_PKG}"
        if command -v curl >/dev/null 2>&1; then
            run_with_progress "Baixando o repositório oficial do Zabbix" curl --fail --location --silent --show-error --retry 3 "$REL_URL" -o "/tmp/${REL_PKG}" ||
                erro "Não há pacote de repositório para ${REPO_FAMILY} ${REPO_VERSION}."
        elif command -v wget >/dev/null 2>&1; then
            run_with_progress "Baixando o repositório oficial do Zabbix" wget -qO "/tmp/${REL_PKG}" "$REL_URL" ||
                erro "Não há pacote de repositório para ${REPO_FAMILY} ${REPO_VERSION}."
        else
            erro "Não há curl ou wget para baixar o repositório Zabbix."
        fi
        run_with_progress "Instalando o pacote de repositório Zabbix" dpkg -i "/tmp/${REL_PKG}"
        run_with_progress "Atualizando a lista de pacotes" apt update -qq ;;
    dnf)
        REL_BASE="https://repo.zabbix.com/zabbix/${ZBX_VER}"
        [[ "$ZBX_VER" != "8.0" ]] || REL_BASE+="/release"
        if [[ "$REPO_FAMILY" == "amazonlinux" ]]; then
            REL_PKG="zabbix-release-latest-${ZBX_VER}.amzn2023.noarch.rpm"
            REL_URL="${REL_BASE}/amazonlinux/2023/${ARCH}/${REL_PKG}"
        elif [[ "$ZBX_VER" == "8.0" ]]; then
            REL_PKG="zabbix-release-latest-${ZBX_VER}.el${REPO_VERSION}.noarch.rpm"
            REL_URL="${REL_BASE}/rhel/${REPO_VERSION}/noarch/${REL_PKG}"
        else
            REL_PKG="zabbix-release-latest-${ZBX_VER}.el${REPO_VERSION}.noarch.rpm"
            REL_URL="${REL_BASE}/rhel/${REPO_VERSION}/${ARCH}/${REL_PKG}"
        fi
        run_with_progress "Instalando o repositório Zabbix" dnf install -y "$REL_URL" ||
            erro "Não foi possível instalar o repositório oficial para ${REPO_FAMILY} ${REPO_VERSION}."
        ;;
    zypper)
        REL_BASE="https://repo.zabbix.com/zabbix/${ZBX_VER}"
        [[ "$ZBX_VER" != "8.0" ]] || REL_BASE+="/release"
        run_with_progress "Adicionando o repositório oficial do Zabbix" \
            zypper --non-interactive addrepo -f "${REL_BASE}/sles/${REPO_VERSION}/${ARCH}/" zabbix
        run_with_progress "Atualizando a lista de pacotes" \
            zypper --non-interactive --gpg-auto-import-keys refresh
        ;;
esac

# --------------------------------------------------------------
# 3. Instalar pacotes
# --------------------------------------------------------------
progress_bar 3 8 "Instalando pacotes do Zabbix ${ZBX_VER}"

if [[ "$TIPO_INSTALACAO" == "1" ]]; then
    if [[ "$DB_TYPE" == "mysql" ]]; then
        case "$PKG_MGR:$WEB_SERVER" in
            apt:apache) run_with_progress "Instalando Zabbix Server, frontend Apache/PHP-FPM e MariaDB" apt install -y zabbix-server-mysql zabbix-frontend-php zabbix-sql-scripts zabbix-agent2 mariadb-server apache2 php-fpm php-mysql ;;
            apt:nginx) run_with_progress "Instalando Zabbix Server, frontend Nginx e MariaDB" apt install -y zabbix-server-mysql zabbix-frontend-php zabbix-nginx-conf zabbix-sql-scripts zabbix-agent2 mariadb-server ;;
            dnf) run_with_progress "Instalando Zabbix Server, frontend e MariaDB" dnf install -y zabbix-server-mysql zabbix-web-mysql zabbix-nginx-conf zabbix-sql-scripts zabbix-agent2 mariadb-server ;;
            zypper) run_with_progress "Instalando Zabbix Server, frontend e MariaDB" zypper --non-interactive install -y zabbix-server-mysql zabbix-web-mysql zabbix-nginx-conf zabbix-sql-scripts zabbix-agent2 mariadb ;;
        esac
    else
        case "$PKG_MGR:$WEB_SERVER" in
            apt:apache) run_with_progress "Instalando Zabbix Server, frontend Apache/PHP-FPM e PostgreSQL" apt install -y zabbix-server-pgsql zabbix-frontend-php zabbix-sql-scripts zabbix-agent2 postgresql php-fpm php-pgsql apache2 ;;
            apt:nginx) run_with_progress "Instalando Zabbix Server, frontend Nginx e PostgreSQL" apt install -y zabbix-server-pgsql zabbix-frontend-php zabbix-nginx-conf zabbix-sql-scripts zabbix-agent2 postgresql php-pgsql ;;
            dnf) run_with_progress "Instalando Zabbix Server, frontend e PostgreSQL" dnf install -y zabbix-server-pgsql zabbix-web-pgsql zabbix-nginx-conf zabbix-sql-scripts zabbix-agent2 postgresql-server php-pgsql ;;
            zypper) run_with_progress "Instalando Zabbix Server, frontend e PostgreSQL" zypper --non-interactive install -y zabbix-server-pgsql zabbix-web-pgsql zabbix-nginx-conf zabbix-sql-scripts zabbix-agent2 postgresql-server php-pgsql ;;
        esac
    fi
else
    case "$DB_TYPE" in
        mysql)
            case "$PKG_MGR" in
                apt) PACOTES_PROXY=(zabbix-proxy-mysql zabbix-sql-scripts zabbix-agent2 mariadb-server) ;;
                dnf) PACOTES_PROXY=(zabbix-proxy-mysql zabbix-sql-scripts zabbix-agent2 mariadb-server) ;;
                zypper) PACOTES_PROXY=(zabbix-proxy-mysql zabbix-sql-scripts zabbix-agent2 mariadb) ;;
            esac ;;
        postgresql)
            case "$PKG_MGR" in
                apt) PACOTES_PROXY=(zabbix-proxy-pgsql zabbix-sql-scripts zabbix-agent2 postgresql) ;;
                dnf) PACOTES_PROXY=(zabbix-proxy-pgsql zabbix-sql-scripts zabbix-agent2 postgresql-server) ;;
                zypper) PACOTES_PROXY=(zabbix-proxy-pgsql zabbix-sql-scripts zabbix-agent2 postgresql-server) ;;
            esac ;;
        sqlite)
            PACOTES_PROXY=(zabbix-proxy-sqlite3 zabbix-sql-scripts zabbix-agent2 sqlite3) ;;
    esac
    case "$PKG_MGR" in
        apt) run_with_progress "Instalando Zabbix Proxy, banco e agente" apt install -y "${PACOTES_PROXY[@]}" ;;
        dnf) run_with_progress "Instalando Zabbix Proxy, banco e agente" dnf install -y "${PACOTES_PROXY[@]}" ;;
        zypper) run_with_progress "Instalando Zabbix Proxy, banco e agente" zypper --non-interactive install -y "${PACOTES_PROXY[@]}" ;;
    esac
fi

# --------------------------------------------------------------
# 4. Configurar banco de dados do Zabbix Server
# Os bancos existentes não são apagados automaticamente.
# --------------------------------------------------------------
DB_PASS=""
ADMIN_PASS=""
ADMIN_SET=0
FRONTEND_URL=""

set_config_value() {
    local arquivo=$1 chave=$2 valor=$3
    if grep -Eq "^[#[:space:]]*${chave}=" "$arquivo"; then
        sed -i -E "s|^[#[:space:]]*${chave}=.*|${chave}=${valor}|" "$arquivo"
    else
        printf '%s=%s\n' "$chave" "$valor" >> "$arquivo"
    fi
}

if [[ "$TIPO_INSTALACAO" == "1" ]]; then
    progress_bar 4 8 "Configurando banco de dados (${DB_TYPE})"

    DB_PASS=$(openssl rand -hex 10)
    ADMIN_PASS=$(openssl rand -hex 8)

    ADMIN_HASH=$(php -r "echo password_hash('${ADMIN_PASS}', PASSWORD_BCRYPT, ['cost' => 10]);")

    if [[ "$DB_TYPE" == "mysql" ]]; then
        run_with_progress "Iniciando MariaDB" systemctl enable --now mariadb

        # Cria o banco apenas quando ele ainda não existe.
        mysql -uroot <<SQL
CREATE DATABASE IF NOT EXISTS zabbix CHARACTER SET utf8mb4 COLLATE utf8mb4_bin;
CREATE USER IF NOT EXISTS 'zabbix'@'localhost' IDENTIFIED BY '${DB_PASS}';
ALTER USER 'zabbix'@'localhost' IDENTIFIED BY '${DB_PASS}';
GRANT ALL PRIVILEGES ON zabbix.* TO 'zabbix'@'localhost';
SET GLOBAL log_bin_trust_function_creators = 1;
FLUSH PRIVILEGES;
SQL

        ZCAT_PATH="/usr/share/zabbix-sql-scripts/mysql/server.sql.gz"
        [[ -f "$ZCAT_PATH" ]] || ZCAT_PATH="/usr/share/zabbix/sql-scripts/mysql/server.sql.gz"
        [[ -f "$ZCAT_PATH" ]] || erro "Esquema SQL do Zabbix não encontrado."
        TABELAS_EXISTENTES=$(mysql -N -uzabbix -p"${DB_PASS}" zabbix -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='zabbix';")
        if [[ "$TABELAS_EXISTENTES" -eq 0 ]]; then
            run_with_progress "Importando o esquema do banco Zabbix" bash -o pipefail -c \
                'zcat "$1" | mysql --default-character-set=utf8mb4 -u"$2" -p"$3" "$4"' \
                _ "$ZCAT_PATH" zabbix "$DB_PASS" zabbix
        else
            warn "Banco MariaDB já contém tabelas. Importação do esquema foi omitida."
        fi

        if mysql -uzabbix -p"${DB_PASS}" zabbix -e \
            "UPDATE users SET passwd='${ADMIN_HASH}', attempt_failed=0, attempt_ip='', attempt_clock=0 WHERE username='Admin';" 2>/dev/null; then
            ADMIN_SET=1
        else
            warn "Não foi possível alterar a senha do Admin. Mantendo padrão Admin/zabbix."
        fi

        set_config_value /etc/zabbix/zabbix_server.conf DBName "$DB_NAME"
        set_config_value /etc/zabbix/zabbix_server.conf DBUser "$DB_USER"
        set_config_value /etc/zabbix/zabbix_server.conf DBPassword "$DB_PASS"
        set_config_value /etc/zabbix/zabbix_server.conf DBHost localhost
    else
        if command -v postgresql-setup >/dev/null &&
            [[ ! -s /var/lib/pgsql/data/PG_VERSION ]]; then
            run_with_progress "Inicializando o cluster PostgreSQL" postgresql-setup --initdb
        fi
        command -v runuser >/dev/null || erro "O comando runuser é necessário para configurar PostgreSQL."
        run_with_progress "Iniciando PostgreSQL" systemctl enable --now postgresql

        runuser -u postgres -- psql <<SQL
DO \$\$
BEGIN
   IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'zabbix') THEN
      CREATE ROLE zabbix LOGIN PASSWORD '${DB_PASS}';
   ELSE
      ALTER ROLE zabbix WITH LOGIN PASSWORD '${DB_PASS}';
   END IF;
END
\$\$;
SQL
        # Cria o banco apenas se ele ainda não existir.
        if ! runuser -u postgres -- psql -tAc "SELECT 1 FROM pg_database WHERE datname='zabbix'" | grep -q 1; then
            runuser -u postgres -- createdb -O zabbix zabbix
        fi

        ZCAT_PATH="/usr/share/zabbix-sql-scripts/postgresql/server.sql.gz"
        [[ -f "$ZCAT_PATH" ]] || ZCAT_PATH="/usr/share/zabbix/sql-scripts/postgresql/server.sql.gz"
        [[ -f "$ZCAT_PATH" ]] || erro "Esquema SQL do Zabbix não encontrado."
        TABELAS_EXISTENTES=$(runuser -u postgres -- psql -tAc "SELECT COUNT(*) FROM pg_tables WHERE schemaname='public';" zabbix)
        if [[ "$TABELAS_EXISTENTES" -eq 0 ]]; then
            run_with_progress "Importando o esquema do banco Zabbix" bash -o pipefail -c \
                'zcat "$1" | runuser -u zabbix -- psql -v ON_ERROR_STOP=1 "$2"' \
                _ "$ZCAT_PATH" zabbix
        else
            warn "Banco PostgreSQL já contém tabelas. Importação do esquema foi omitida."
        fi

        if runuser -u zabbix -- psql zabbix -c \
            "UPDATE users SET passwd='${ADMIN_HASH}', attempt_failed=0, attempt_ip='', attempt_clock=0 WHERE username='Admin';" >/dev/null 2>&1; then
            ADMIN_SET=1
        else
            warn "Não foi possível alterar a senha do Admin. Mantendo Admin/zabbix."
        fi

        set_config_value /etc/zabbix/zabbix_server.conf DBName "$DB_NAME"
        set_config_value /etc/zabbix/zabbix_server.conf DBUser "$DB_USER"
        set_config_value /etc/zabbix/zabbix_server.conf DBPassword "$DB_PASS"
        set_config_value /etc/zabbix/zabbix_server.conf DBHost localhost
    fi
elif [[ "$TIPO_INSTALACAO" == "2" && "$DB_TYPE" != "sqlite" ]]; then
    progress_bar 4 8 "Configurando banco local do Zabbix Proxy (${DB_TYPE})"
    DB_NAME="zabbix_proxy"
    DB_USER="zabbix_proxy"
    DB_PASS=$(openssl rand -hex 12)

    if [[ "$DB_TYPE" == "mysql" ]]; then
        run_with_progress "Iniciando MariaDB" systemctl enable --now mariadb
        mysql -uroot <<SQL
CREATE DATABASE IF NOT EXISTS ${DB_NAME} CHARACTER SET utf8mb4 COLLATE utf8mb4_bin;
CREATE USER IF NOT EXISTS '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';
ALTER USER '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';
GRANT ALL PRIVILEGES ON ${DB_NAME}.* TO '${DB_USER}'@'localhost';
FLUSH PRIVILEGES;
SQL
        ZCAT_PATH="/usr/share/zabbix-sql-scripts/mysql/proxy.sql.gz"
        [[ -f "$ZCAT_PATH" ]] || ZCAT_PATH="/usr/share/zabbix/sql-scripts/mysql/proxy.sql.gz"
        [[ -f "$ZCAT_PATH" ]] || erro "Esquema SQL do Proxy não foi encontrado."
        TABELAS_EXISTENTES=$(mysql -N -u"${DB_USER}" -p"${DB_PASS}" "$DB_NAME" \
            -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='${DB_NAME}';")
        if [[ "$TABELAS_EXISTENTES" -eq 0 ]]; then
            run_with_progress "Importando o esquema do Proxy" bash -o pipefail -c \
                'zcat "$1" | mysql --default-character-set=utf8mb4 -u"$2" -p"$3" "$4"' \
                _ "$ZCAT_PATH" "$DB_USER" "$DB_PASS" "$DB_NAME"
        else
            warn "Banco do Proxy já contém tabelas. A estrutura existente foi preservada."
        fi
    else
        if command -v postgresql-setup >/dev/null &&
            [[ ! -s /var/lib/pgsql/data/PG_VERSION ]]; then
            run_with_progress "Inicializando o cluster PostgreSQL" postgresql-setup --initdb
        fi
        command -v runuser >/dev/null || erro "O comando runuser é necessário para configurar PostgreSQL."
        run_with_progress "Iniciando PostgreSQL" systemctl enable --now postgresql
        runuser -u postgres -- psql -tc "SELECT 1 FROM pg_roles WHERE rolname='${DB_USER}'" |
            grep -q 1 || runuser -u postgres -- createuser "$DB_USER"
        runuser -u postgres -- psql -c \
            "ALTER ROLE ${DB_USER} WITH LOGIN PASSWORD '${DB_PASS}';"
        if ! runuser -u postgres -- psql -tAc \
            "SELECT 1 FROM pg_database WHERE datname='${DB_NAME}'" | grep -q 1; then
            runuser -u postgres -- createdb -O "$DB_USER" "$DB_NAME"
        fi
        ZCAT_PATH="/usr/share/zabbix-sql-scripts/postgresql/proxy.sql.gz"
        [[ -f "$ZCAT_PATH" ]] || ZCAT_PATH="/usr/share/zabbix/sql-scripts/postgresql/proxy.sql.gz"
        [[ -f "$ZCAT_PATH" ]] || erro "Esquema SQL do Proxy não foi encontrado."
        TABELAS_EXISTENTES=$(runuser -u postgres -- psql -tAc \
            "SELECT COUNT(*) FROM pg_tables WHERE schemaname='public';" "$DB_NAME")
        if [[ "$TABELAS_EXISTENTES" -eq 0 ]]; then
            run_with_progress "Importando o esquema do Proxy" bash -o pipefail -c \
                'zcat "$1" | runuser -u zabbix -- psql -v ON_ERROR_STOP=1 "$2"' \
                _ "$ZCAT_PATH" "$DB_NAME"
        else
            warn "Banco do Proxy já contém tabelas. A estrutura existente foi preservada."
        fi
    fi
elif [[ "$TIPO_INSTALACAO" == "2" ]]; then
    progress_bar 4 8 "Preparando banco SQLite do Zabbix Proxy"
    DB_NAME="/var/lib/zabbix/zabbix_proxy.db"
    ZCAT_PATH="/usr/share/zabbix-sql-scripts/sqlite3/proxy.sql"
    [[ -f "$ZCAT_PATH" ]] || ZCAT_PATH="/usr/share/zabbix/sql-scripts/sqlite3/proxy.sql"
    [[ -f "$ZCAT_PATH" ]] || erro "Esquema SQLite do Proxy não foi encontrado."
    install -d -o zabbix -g zabbix /var/lib/zabbix
    if [[ ! -s "$DB_NAME" ]]; then
        sqlite3 "$DB_NAME" < "$ZCAT_PATH"
    else
        warn "Banco SQLite do Proxy já existe e será preservado."
    fi
    chown zabbix:zabbix "$DB_NAME"
fi

# --------------------------------------------------------------
# 5. Configurar frontend e serviços
# --------------------------------------------------------------
if [[ "$TIPO_INSTALACAO" == "1" ]]; then
    progress_bar 5 8 "Ajustando frontend e PHP-FPM"
    IP_SERVIDOR=$(hostname -I | awk '{print $1}')
    [[ -n "$IP_SERVIDOR" ]] || erro "Não foi possível detectar o IP para a URL do frontend."

    if [[ "$WEB_SERVER" == "apache" ]]; then
        PHP_VERSION=$(php -r 'echo PHP_MAJOR_VERSION . "." . PHP_MINOR_VERSION;')
        PHP_FPM_SOCKET="/run/php/php${PHP_VERSION}-fpm.sock"
        a2enmod proxy proxy_fcgi setenvif >/dev/null
        cat > /etc/apache2/conf-available/zabbix-php-fpm.conf <<APACHECONF
Alias /zabbix /usr/share/zabbix
<Directory /usr/share/zabbix>
    Options FollowSymLinks
    AllowOverride None
    Require all granted
    DirectoryIndex index.php
</Directory>
<FilesMatch \.php$>
    SetHandler "proxy:unix:${PHP_FPM_SOCKET}|fcgi://localhost/"
</FilesMatch>
APACHECONF
        a2enconf zabbix-php-fpm >/dev/null
        FRONTEND_URL="http://${IP_SERVIDOR}/zabbix"
        PHP_INI="/etc/php/${PHP_VERSION}/fpm/php.ini"
    else
        rm -f /etc/nginx/sites-enabled/default
        NGINX_CONF=""
        for arquivo in /etc/zabbix/nginx.conf /etc/nginx/conf.d/zabbix.conf /etc/nginx/sites-enabled/zabbix.conf; do
            if [[ -f "$arquivo" ]]; then NGINX_CONF=$arquivo; break; fi
        done
        [[ -n "$NGINX_CONF" ]] || erro "Configuração Nginx do frontend Zabbix não encontrada."
        if [[ "$NGINX_CONF" == "/etc/zabbix/nginx.conf" ]]; then
            sed -i -E 's/^[[:space:]]*#[[:space:]]*(listen[[:space:]]+8080;)/\1/' "$NGINX_CONF"
            sed -i -E 's/^[[:space:]]*#[[:space:]]*(server_name[[:space:]]+example\.com;)/\1/' "$NGINX_CONF"
        fi
        FRONTEND_PORT=$(grep -E '^[[:space:]]*listen[[:space:]]+' "$NGINX_CONF" | head -n 1 | grep -oE '[0-9]+' | tail -n 1 || true)
        FRONTEND_PORT=${FRONTEND_PORT:-80}
        FRONTEND_URL="http://${IP_SERVIDOR}"
        [[ "$FRONTEND_PORT" == "80" ]] || FRONTEND_URL+=":${FRONTEND_PORT}"
        if grep -Eq '^[[:space:]]*location[[:space:]]+/zabbix' "$NGINX_CONF"; then FRONTEND_URL+="/zabbix"; fi
        PHP_INI=$(php -i 2>/dev/null | grep -oP 'Loaded Configuration File => \\K.*' || true)
    fi
    if [[ -n "$PHP_INI" && -f "$PHP_INI" ]]; then
        sed -i -E 's/^[;[:space:]]*date.timezone[[:space:]]*=.*/date.timezone = America\/Sao_Paulo/' "$PHP_INI"
    else
        warn "php.ini não localizado. Ajuste o timezone manualmente se necessário."
    fi
else
    progress_bar 5 8 "Configurando endereço do servidor e banco do Proxy"
    PROXY_CONF="/etc/zabbix/zabbix_proxy.conf"
    [[ -f "$PROXY_CONF" ]] || erro "Arquivo de configuração do Proxy não foi encontrado."
    PROXY_NAME="proxy-$(hostname -s)"
    set_config_value "$PROXY_CONF" Server "$PROXY_SERVER"
    set_config_value "$PROXY_CONF" ServerActive "$PROXY_SERVER"
    set_config_value "$PROXY_CONF" Hostname "$PROXY_NAME"
    set_config_value "$PROXY_CONF" DBName "$DB_NAME"
    if [[ "$DB_TYPE" != "sqlite" ]]; then
        set_config_value "$PROXY_CONF" DBUser "$DB_USER"
        set_config_value "$PROXY_CONF" DBPassword "$DB_PASS"
        [[ "$DB_TYPE" != "postgresql" ]] || set_config_value "$PROXY_CONF" DBHost localhost
    fi
    chown zabbix:zabbix "$PROXY_CONF"
    chmod 640 "$PROXY_CONF"
fi

progress_bar 6 8 "Iniciando serviços"
run_with_progress "Recarregando a configuração do systemd" systemctl daemon-reload
if [[ "$TIPO_INSTALACAO" == "1" ]]; then
    UNIT_FILES=$(systemctl list-unit-files --type=service --no-legend --no-pager) ||
        erro "Não foi possível consultar os serviços systemd."
    PHP_FPM=$(awk '$1 ~ /^php([0-9.]+)?-fpm\.service$/ && !encontrado { print $1; encontrado=1 }' <<<"$UNIT_FILES")
    [[ -n "$PHP_FPM" ]] ||
        erro "PHP-FPM não foi localizado. Verifique se os pacotes do frontend foram instalados."
    systemctl enable "$PHP_FPM" ||
        warn "Não foi possível habilitar ${PHP_FPM} na inicialização; será iniciado agora."
    run_with_progress "Iniciando ${PHP_FPM}" systemctl restart "$PHP_FPM"
    if [[ "$WEB_SERVER" == "apache" ]]; then
        run_with_progress "Iniciando Apache, Zabbix Server e agente" systemctl restart zabbix-server zabbix-agent2 apache2
        systemctl enable zabbix-server zabbix-agent2 apache2 || warn "Um ou mais serviços não puderam ser habilitados na inicialização."
    else
        run_with_progress "Iniciando Zabbix Server, agente e Nginx" systemctl restart zabbix-server zabbix-agent2 nginx
        systemctl enable zabbix-server zabbix-agent2 nginx || warn "Um ou mais serviços não puderam ser habilitados na inicialização."
    fi
else
    run_with_progress "Iniciando Zabbix Proxy e agente" \
        systemctl restart zabbix-proxy zabbix-agent2
    systemctl enable zabbix-proxy zabbix-agent2 ||
        warn "Um ou mais serviços do Proxy não puderam ser habilitados na inicialização."
fi

if [[ "$TIPO_INSTALACAO" == "1" ]]; then
    if [[ "$WEB_SERVER" == "apache" ]]; then SERVICOS_VALIDAR=(zabbix-server zabbix-agent2 apache2 "$PHP_FPM"); else SERVICOS_VALIDAR=(zabbix-server zabbix-agent2 nginx "$PHP_FPM"); fi
else
    SERVICOS_VALIDAR=(zabbix-proxy zabbix-agent2)
fi
for servico in "${SERVICOS_VALIDAR[@]}"; do
    if ! systemctl is-active --quiet "$servico"; then
        journalctl -u "$servico" -n 30 --no-pager >&2 || true
        erro "O serviço ${servico} não ficou ativo; instalação interrompida antes de exibir sucesso."
    fi
done

if [[ "$PKG_MGR" == "dnf" ]] && command -v getenforce >/dev/null &&
    [[ "$(getenforce)" == "Enforcing" ]] && [[ "$TIPO_INSTALACAO" == "1" ]]; then
    warn "SELinux está em modo Enforcing; o frontend pode precisar da permissão httpd_can_connect_zabbix."
    [[ "$DB_TYPE" != "postgresql" ]] ||
        warn "Para PostgreSQL local, consulte também: setsebool -P httpd_can_network_connect_db on"
fi

# --------------------------------------------------------------
# 6. Finalização + credenciais
# --------------------------------------------------------------
progress_bar 7 8 "Criando credenciais e preparando o resumo"
CRED_FILE="/root/zabbix-credentials-$(date +%Y%m%d-%H%M%S).txt"
IP_SERVIDOR=$(hostname -I | awk '{print $1}')

{
echo "=============================================================="
echo " Zabbix ${ZBX_VER} - Credenciais geradas automaticamente"
echo " Data: $(date '+%Y-%m-%d %H:%M:%S')"
echo " Host: $(hostname) ($(hostname -I | awk '{print $1}'))"
echo "=============================================================="
echo ""
if [[ -n "$DB_PASS" ]]; then
echo " USUÁRIO E SENHA DO BANCO DE DADOS (${DB_TYPE})"
echo "   Host.....: localhost"
echo "   Database.: ${DB_NAME}"
echo "   Usuário..: ${DB_USER}"
echo "   Senha....: ${DB_PASS}"
echo ""
fi
if [[ "$TIPO_INSTALACAO" == "1" ]]; then
    echo " USUÁRIO E SENHA DO ZABBIX"
    echo "   URL......: ${FRONTEND_URL}"
    echo "   Usuário..: Admin"
    if [[ "$ADMIN_SET" -eq 1 ]]; then
        echo "   Senha....: ${ADMIN_PASS}"
    else
        echo "   Senha....: zabbix (senha padrão; não foi possível alterá-la)"
    fi
else
    echo " IDENTIFICAÇÃO DO ZABBIX PROXY"
    echo "   Nome.....: ${PROXY_NAME}"
    echo "   Server...: ${PROXY_SERVER}"
    [[ -z "$DB_PASS" ]] || echo "   Banco....: ${DB_TYPE} (${DB_NAME})"
    [[ "$DB_TYPE" != "sqlite" ]] || echo "   Banco....: SQLite (${DB_NAME})"
fi
echo " Guarde este arquivo em local seguro. Remova-o após anotar."
echo "=============================================================="
} | tee "$CRED_FILE"
chmod 600 "$CRED_FILE"

echo -e "\n${GREEN}============================================================${NC}"
echo -e "${GREEN}          🎉 INSTALAÇÃO CONCLUÍDA COM SUCESSO! 🎉          ${NC}"
echo -e "${GREEN}============================================================${NC}"
echo -e "Versão instalada: ${CYAN}Zabbix ${ZBX_VER}${NC}"
if [[ "$TIPO_INSTALACAO" == "1" ]]; then
    echo -e "Frontend......: ${CYAN}${FRONTEND_URL}${NC}"
    echo -e "\n${CYAN}┌──────────────── USUÁRIO E SENHA DO ZABBIX ────────────────┐${NC}"
    if [[ "$ADMIN_SET" -eq 1 ]]; then
        echo -e "${CYAN}│${NC} Usuário Zabbix: ${YELLOW}Admin${NC}"
        echo -e "${CYAN}│${NC} Senha Zabbix..: ${YELLOW}${ADMIN_PASS}${NC}"
    else
        echo -e "${CYAN}│${NC} Usuário Zabbix: ${YELLOW}Admin${NC}"
        echo -e "${CYAN}│${NC} Senha Zabbix..: ${YELLOW}zabbix${NC} (altere no primeiro login)"
    fi
    echo -e "${CYAN}└────────────────────────────────────────────────────────────┘${NC}"
else
    echo -e "Proxy.........: ${CYAN}${PROXY_NAME}${NC}"
    echo -e "Servidor Zabbix: ${CYAN}${PROXY_SERVER}:10051${NC}"
fi

if [[ -n "$DB_PASS" ]]; then
    echo -e "\n${CYAN}┌────────────── USUÁRIO E SENHA DO BANCO DE DADOS ──────────┐${NC}"
    echo -e "${CYAN}│${NC} Tipo do banco.: ${YELLOW}${DB_TYPE}${NC}"
    echo -e "${CYAN}│${NC} Banco.........: ${YELLOW}${DB_NAME}${NC}"
    echo -e "${CYAN}│${NC} Usuário.......: ${YELLOW}${DB_USER}${NC}"
    echo -e "${CYAN}│${NC} Senha.........: ${YELLOW}${DB_PASS}${NC}"
    echo -e "${CYAN}│${NC} Host..........: ${YELLOW}localhost${NC}"
    echo -e "${CYAN}└────────────────────────────────────────────────────────────┘${NC}"
fi
if [[ "$TIPO_INSTALACAO" == "2" && "$DB_TYPE" == "sqlite" ]]; then
    echo -e "\n${CYAN}┌────────────── BANCO LOCAL DO ZABBIX PROXY ────────────────┐${NC}"
    echo -e "${CYAN}│${NC} Tipo do banco.: ${YELLOW}SQLite${NC}"
    echo -e "${CYAN}│${NC} Arquivo.......: ${YELLOW}${DB_NAME}${NC}"
    echo -e "${CYAN}└────────────────────────────────────────────────────────────┘${NC}"
fi

echo -e "\nCredenciais salvas em: ${CYAN}${CRED_FILE}${NC} (permissão 600)"
echo -e "${YELLOW}Anote e depois apague o arquivo:${NC} rm -f ${CRED_FILE}"

if [[ "$TIPO_INSTALACAO" == "1" && "$ZBX_VER" == "8.0" ]]; then
    echo -e "\n${YELLOW}Zabbix 8.0 LTS:${NC}"
    echo "- Versão com suporte de longo prazo."
    echo "- Mantenha o servidor atualizado com os pacotes oficiais da versão 8.0."
fi

progress_bar 8 8 "Instalação concluída"
