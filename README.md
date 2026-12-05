# Zabbix - instalação automática em português

Scripts de instalação e configuração do Zabbix para distribuições Linux.
Os arquivos usam UTF-8 e comentários em português brasileiro.

## Scripts principais

- `instalador-zabbix-universal.sh`: detecta a distribuição, versão, arquitetura e gerenciador de pacotes;
  instala Zabbix Server ou Proxy (7.0 LTS/8.0 LTS) com MySQL/MariaDB, PostgreSQL ou SQLite.
- `instalador-proxy-zabbix.sh`: atalho que inicia a instalação universal do Proxy.
- `configurar-alta-disponibilidade-zabbix.sh`: detecta o sistema e configura o nó HA oficial do Zabbix.
- `monitorar-internet-zabbix.py`: mede e envia latência, jitter, perda e velocidade para o Zabbix.

## Sistemas identificados pelo instalador

O instalador identifica automaticamente o sistema em `/etc/os-release` e escolhe `apt`,
`dnf` ou `zypper`. Os repositórios oficiais foram verificados para Ubuntu 20.04/22.04/24.04,
Debian 11/12/13, RHEL compatível 8/9/10 e Amazon Linux 2023 (Zabbix 7.0 LTS);
SLES/openSUSE Leap 15 tem repositório para Zabbix 7.0 LTS. O instalador funciona em `x86_64` e `aarch64`;
`armv7l` está limitado a sistemas com `apt`. Ele valida a combinação antes de alterar
o sistema e interrompe com uma explicação quando não identifica uma versão suportada.

Derivadas do Ubuntu só são aceitas quando informam a versão-base (`UBUNTU_CODENAME`)
ou possuem um mapeamento conhecido. Zabbix 8.0 LTS no SLES 15 é bloqueado porque o
repositório oficial correspondente não está publicado.

Isso não significa compatibilidade com toda distribuição Linux: Alpine, Arch, NixOS,
Fedora e sistemas sem systemd não estão incluídos. A disponibilidade dos pacotes do
Zabbix também depende da versão e arquitetura publicadas no repositório oficial.

O atalho `instalador-proxy-zabbix.sh` usa o mesmo detector e permite selecionar a versão
LTS e o banco local. Para definir as opções sem alterar o script, use `ZABBIX_VERSAO`
(`7.0` ou `8.0`) e `ZABBIX_BANCO` (`mysql`, `postgresql` ou `sqlite`).

Em sistemas RHEL com SELinux `Enforcing`, o instalador mantém a política ativa e avisa
quando o frontend pode exigir ajustes de booleanos SELinux.

## Comandos prontos

Cada arquivo abaixo contém um único comando de terminal, pronto para copiar e colar.
Ele baixa o script correspondente do GitHub, executa com `sudo` e remove o temporário.

- `comandos-instalar-zabbix-server.sh`
- `comandos-instalar-proxy-zabbix.sh`
- `comandos-configurar-ha-zabbix.sh`

Execute scripts com privilégios administrativos somente em servidores preparados:

```bash
sudo bash ./instalador-zabbix-universal.sh
```

Ao concluir, os instaladores exibem separadamente:

- o usuário e a senha do Zabbix;
- o usuário e a senha do banco de dados;
- o endereço do frontend;
- o caminho do arquivo protegido com permissão `600`.
