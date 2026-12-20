# Revisão do pacote Zabbix

Revisei os arquivos de shell, Python e o README. As pastas `.pytest_cache` e `__pycache__` contêm artefatos gerados, não scripts de instalação; não as copiei para a entrega.

## Resultado geral

A organização faz sentido: há um instalador universal, atalhos para Server/Proxy/HA, auxiliares do Telegram e um monitor independente. O instalador principal tem validação da distribuição e não reinstala o esquema de um banco que já contém tabelas. O script de HA usa o recurso nativo do Zabbix, com cópia de segurança e confirmação antes de alterar a configuração.

## Pontos que precisam de atenção

1. **Senha padrão de contingência no instalador** (`instalador-zabbix-universal.sh`): se a alteração da senha `Admin` falhar, a instalação continua e informa que manteve `Admin/zabbix`. Esse fallback é previsível e perigoso em um servidor exposto. Recomendo fazer a instalação falhar nesse caso ou exigir uma senha nova antes de expor o frontend.
2. **Credenciais em argumentos de processo**: chamadas MySQL usam `-p"$DB_PASS"`, que pode aparecer brevemente na lista de processos. Prefira um arquivo de opções temporário `0600`, removido por `trap`, ou outro mecanismo que não passe a senha como argumento.
3. **Configuração de PostgreSQL e caracteres especiais**: senhas aleatórias em hexadecimal são seguras para SQL, mas qualquer evolução para senha fornecida pelo usuário precisa escapar corretamente os literais SQL. Mantenha esse cuidado nas rotinas de criação/alteração de usuário.
4. **HA** (`configurar-alta-disponibilidade-zabbix.sh`): a busca de configuração lista `/usr/local/etc/zabbix/zabbix_server.conf` duas vezes; remova a duplicata. O script altera somente o nó local. O README deve continuar deixando claro que cada nó precisa de nome/endereço exclusivo e o mesmo banco compartilhado.
5. **Alertas Telegram** (`configurar-alertas-telegram-zabbix.py`): nomes de hosts, itens e limites são fixos (`Internet-monitor`, `Zabbix server`, `NOTE-ZVF8`, 450 Mbps etc.). O script para se algum host/item não existir. Tornar esses valores configuráveis evitaria uma falha comum em instalações com nomes diferentes. Também convém validar lista vazia/duplicada ao localizar tipo de mídia e ação.
6. **Comandos de download**: os comandos são compactos e verificam o resultado, mas executam diretamente o que o branch `main` entregar. Para reprodutibilidade, documente uma versão/tag ou hash revisado. O `sed -i` usado para CRLF é específico de GNU/Linux, adequado ao destino descrito.
7. **Webhook Telegram**: o download valida campos básicos e evita sobrescrita, o que é bom. A URL é do repositório oficial do Zabbix e acompanha a branch de release 8.0; vale revisar quando atualizar a versão suportada.

## Monitor de internet

O original mede a conectividade do host onde roda o processo. Ele não reconhece operadoras, não descobre várias WANs, usa uma única rota escolhida pelo sistema e envia todas as medições para um único host `Internet-monitor`. A configuração cria itens trapper, mas não cria gráficos/triggers. O `speedtest-cli` é opcional; sem ele, download e upload ficam ausentes. A métrica chamada “perda de pacotes” é baseada em falhas ao abrir TCP para dois DNS públicos, não em ICMP, portanto deve ser lida como falha de conexão TCP.

A cópia revisada agora enumera interfaces que aparecem em rotas IPv4 padrão e tenta identificar a organização da operadora via `ipinfo.io`, usando `curl --interface`. Como o Linux não sabe o nome comercial da operadora, essa identificação pode retornar o ASN/organização, ficar indisponível ou identificar uma operadora de trânsito. Ela compartilha o IP público com o serviço de consulta. Uma segunda rota padrão é listada, mas as medições continuam seguindo a decisão normal do kernel. Medir cada link separadamente requer roteamento por política configurado no sistema; uma WAN com failover dentro do modem aparece como uma só rota.

## Arquivos incluídos na revisão

`instalador-zabbix-universal.sh`, `instalador-proxy-zabbix.sh`, `configurar-alta-disponibilidade-zabbix.sh`, `baixar-webhook-telegram-zabbix.sh`, `configurar-alertas-telegram-zabbix.py`, `monitorar-internet-zabbix.py`, os cinco arquivos `comandos-*.sh` originais e `README.md`.

A entrega adiciona `comandos-instalar-monitor-internet.sh` e documenta o modo de uso. A linha de instalação baixa a RAW, instala em `/usr/local/bin` e aplica `root:root` e modo `755`. Para que ela instale a versão melhorada, publique primeiro o `monitorar-internet-zabbix.py` revisado nesse caminho no GitHub.

