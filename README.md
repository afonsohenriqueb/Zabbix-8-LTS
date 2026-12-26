# Zabbix - instalação automática em português

Scripts de instalação e configuração do Zabbix para distribuições Linux.
Os arquivos usam UTF-8 e comentários em português brasileiro.

## Scripts principais

- `instalador-zabbix-universal.sh`: detecta a distribuição, versão, arquitetura e gerenciador de pacotes;
  instala Zabbix Server ou Proxy (7.0 LTS/8.0 LTS) com MySQL/MariaDB, PostgreSQL ou SQLite.
- `instalador-proxy-zabbix.sh`: atalho que inicia a instalação universal do Proxy.
- `configurar-alta-disponibilidade-zabbix.sh`: detecta o sistema e configura o nó HA oficial do Zabbix.
- `monitorar-internet-zabbix.py`: mede latência TCP, jitter, perda e velocidade e envia os resultados ao Zabbix.
- `baixar-webhook-telegram-zabbix.sh`: baixa o webhook oficial do Telegram para Zabbix 8.0 LTS.
- `configurar-alertas-telegram-zabbix.py`: cria alertas de velocidade, CPU e memória e os encaminha ao Telegram.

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

## Servidor web do frontend

O instalador universal aceita a opção `--web apache` ou `--web nginx` para instalações do Zabbix Server.
O padrão continua sendo `nginx` para preservar o comportamento anterior. No Ubuntu/Debian,
Apache 2.4 é configurado com PHP-FPM por meio de `proxy_fcgi`; o frontend fica disponível em
`http://IP_DO_SERVIDOR/zabbix`. A opção Apache nesta versão está habilitada para sistemas
baseados em APT; em distribuições RPM/SUSE, use Nginx até que o perfil Apache específico
dessas famílias seja implementado e validado.

Exemplo para Ubuntu Server 24.04, Zabbix Server com MariaDB e Apache + PHP-FPM:

```bash
sudo bash ./instalador-zabbix-universal.sh --tipo server --versao 8.0 --banco mysql --web apache
```

Para manter Nginx, informe `--web nginx` ou omita `--web`.

## Comandos prontos

Cada arquivo abaixo contém um único comando de terminal, pronto para copiar e colar.
Ele baixa e executa o script correspondente do GitHub e remove o temporário.

- `comandos-instalar-zabbix-server.sh`
- `comandos-instalar-proxy-zabbix.sh`
- `comandos-configurar-ha-zabbix.sh`
- `comandos-baixar-webhook-telegram.sh`
- `comandos-configurar-alertas-telegram.sh`
- `comandos-instalar-monitor-internet.sh`

Execute scripts com privilégios administrativos somente em servidores preparados:

```bash
sudo bash ./instalador-zabbix-universal.sh
```

Ao concluir, os instaladores exibem separadamente:

- o usuário e a senha do Zabbix;
- o usuário e a senha do banco de dados;
- o endereço do frontend;
- o caminho do arquivo protegido com permissão `600`.

## Monitoramento da conexão de internet

O monitor Python cria o host `Internet-monitor`, os itens trapper e o grupo `Internet`.
Ele consulta os servidores DNS públicos por TCP na porta 53 e, se `speedtest-cli`
estiver instalado, também mede download e upload. A senha da API é solicitada sem
exibição; as chamadas autenticadas usam o cabeçalho Bearer do Zabbix 8.

Para baixar a versão publicada no GitHub, instalar em `/usr/local/bin` e aplicar
permissão executável em uma única linha, use:

```bash
bash ./comandos-instalar-monitor-internet.sh
```

O comando usa `sudo` internamente e tenta `curl` ou `wget`. Ele grava o script como
`root:root` com modo `755`. Para baixar e instalar manualmente em uma linha:

```bash
sudo bash -c 'set -eu; tmp="$(mktemp)"; trap '\''rm -f -- "$tmp"'\'' EXIT; curl --fail --location --silent --show-error "https://raw.githubusercontent.com/afonsohenriqueb/Zabbix-8-LTS/refs/heads/main/monitorar-internet-zabbix.py" -o "$tmp"; install -D -o root -g root -m 755 "$tmp" /usr/local/bin/monitorar-internet-zabbix.py'
```

Na inicialização, o script enumera interfaces com rota IPv4 padrão e tenta identificar
a organização/operadora consultando `ipinfo.io` com a interface vinculada. Essa
consulta compartilha o IP público com o serviço. O nome comercial não é fornecido
confiavelmente pelo Linux, então a identificação pode resultar em ASN ou nome de
empresa e pode falhar quando `curl` está ausente, a interface não tem saída ou há
políticas de roteamento específicas. As medições seguem a rota que o sistema escolher.
Se há duas rotas padrão, o script lista as duas, mas não mede cada uma isoladamente:
isso exige roteamento por política no Linux. Uma conexão única com failover no modem
também aparece como uma só rota.

No servidor Zabbix, configure o host e os itens uma vez (ajuste a velocidade contratada):

```bash
ZABBIX_SERVER=127.0.0.1 ZABBIX_API_URL=http://192.168.1.8:8080/api_jsonrpc.php \
  python3 monitorar-internet-zabbix.py --configurar-apenas --velocidade 900
```

O padrão da velocidade contratada é 900 Mbps e o intervalo é 300 segundos (5 minutos).
No Ubuntu/Zorin, instale o medidor de velocidade com
`sudo apt-get install -y speedtest-cli`; sem ele, o script continuará medindo latência,
jitter e perda, mas omitirá download e upload.
Para manter o monitoramento ativo após sair do SSH, instale o script e execute-o como
serviço do systemd:

```bash
sudo install -o root -g root -m 755 monitorar-internet-zabbix.py /usr/local/bin/monitorar-internet-zabbix.py
sudo tee /etc/systemd/system/zabbix-internet-monitor.service >/dev/null <<'EOF'
[Unit]
Description=Monitoramento de internet para Zabbix
After=network-online.target zabbix-server.service
Wants=network-online.target

[Service]
Type=simple
User=zabbix
Group=zabbix
Environment=ZABBIX_SERVER=127.0.0.1
Environment=INTERVALO=300
ExecStart=/usr/bin/python3 -u /usr/local/bin/monitorar-internet-zabbix.py
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable --now zabbix-internet-monitor.service
```

Como o monitor roda no próprio servidor, `ZABBIX_SERVER` usa `127.0.0.1` para que
as métricas enviadas por trapper correspondam aos endereços locais permitidos por padrão.
Se o monitor rodar em outro computador, permita o IP desse computador nos itens trapper
e use o endereço do servidor em `ZABBIX_SERVER`. Defina `ZABBIX_API_URL` com a URL real
da API durante a configuração; o padrão assume a porta `8080`. Para conferir o serviço,
use `sudo systemctl status zabbix-internet-monitor.service` e
`sudo journalctl -u zabbix-internet-monitor.service -f`. Como o exemplo usa HTTP,
execute a configuração da API apenas em uma rede confiável.

## Alertas do Zabbix pelo Telegram

Para o Zabbix 8.0 LTS, use o webhook oficial mantido pelo projeto Zabbix. O script
abaixo baixa o arquivo YAML oficial para importação no frontend; não instala código
customizado no servidor, não solicita o token do bot e não sobrescreve um arquivo já
existente.

```bash
bash ./baixar-webhook-telegram-zabbix.sh
```

O YAML é salvo no diretório atual. Se executar pelo SSH e abrir o frontend em outro
computador, transfira o arquivo para esse computador antes de importá-lo, por exemplo:
`scp seu_usuario@IP_DO_SERVIDOR:/home/seu_usuario/media_telegram_zabbix_8.0.yaml .`

No Telegram:

1. Crie um bot com `@BotFather` usando `/newbot` e guarde o token em local seguro.
2. Envie `/start` para o bot. Para notificações pessoais, obtenha seu chat ID com
   `@myidbot` usando `/getid`; para grupos, adicione o bot e `@myidbot` ao grupo e
   envie `/getgroupid@myidbot`.

No frontend do Zabbix:

1. Acesse **Alertas > Tipos de mídia > Importar** e selecione
   `media_telegram_zabbix_8.0.yaml`.
2. Abra o tipo **Telegram**, informe o token em `api_token`, escolha um modo de
   formatação (`html`, `markdown` ou `markdownv2`) em `api_parse_mode` e habilite o tipo.
3. Em **Usuários**, edite o usuário que receberá as mensagens e adicione a mídia
   **Telegram**. No campo **Enviar para**, informe o chat ID (ou o ID do grupo).
4. Em **Alertas > Ações**, crie uma ação de trigger e adicione uma operação para enviar
   mensagens a esse usuário usando a mídia **Telegram**. Configure também uma operação
   de recuperação para receber a notificação quando o problema for resolvido. Sem uma
   ação habilitada, o tipo de mídia sozinho não envia alertas.

Para receber alertas de todas as severidades, não adicione uma condição de severidade
à ação. Isso envia notificações de problemas de trigger e suas recuperações; não envia
cada valor coletado nem mensagens de log. A documentação oficial detalha a configuração
de bots, grupos, usuários e ações:
<https://www.zabbix.com/integrations/telegram>.
Não publique o token do bot em scripts, repositórios ou mensagens; configure-o somente
no tipo de mídia do frontend e, se ele for exposto, gere outro pelo `@BotFather`.

Depois que a mídia Telegram estiver testada e habilitada, o comando abaixo cria ou
atualiza cinco triggers e uma ação para o usuário `Admin`. O programa solicita a senha
da API sem exibi-la, associa o Chat ID à mídia Telegram e mostra um resumo para
confirmação antes de alterar o Zabbix:

```bash
bash ./comandos-configurar-alertas-telegram.sh
```

Os limites são: download abaixo de 450 Mbps pela média de 30 minutos, CPU acima de 85%
por 5 minutos e memória acima de 90% por 5 minutos nos hosts `Zabbix server` e
`NOTE-ZVF8`. As mensagens de problema e recuperação são em português UTF-8.
O comando não cria alertas de temperatura porque os hosts ainda não têm itens de
sensores configurados; essa coleta precisa ser instalada antes.
