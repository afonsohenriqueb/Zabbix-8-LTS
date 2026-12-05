#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Cria triggers de rede, CPU e memória e os encaminha ao Telegram no Zabbix 8."""

import getpass
import json
import os
import re
import sys
import urllib.request
from urllib.error import HTTPError, URLError


URL_PADRAO = "http://192.168.1.8:8080/api_jsonrpc.php"
USUARIO_PADRAO = "Admin"
USUARIO_DESTINO_PADRAO = "Admin"
NOME_ACAO = "Alertas de monitoramento - Telegram"


def api(url, metodo, parametros, token=None):
    """Executa uma chamada autenticada à API JSON-RPC do Zabbix."""
    dados = {"jsonrpc": "2.0", "method": metodo, "params": parametros, "id": 1}
    cabecalhos = {"Content-Type": "application/json-rpc"}
    if token:
        cabecalhos["Authorization"] = f"Bearer {token}"

    requisicao = urllib.request.Request(
        url,
        data=json.dumps(dados, ensure_ascii=False).encode("utf-8"),
        headers=cabecalhos,
    )
    try:
        with urllib.request.urlopen(requisicao, timeout=30) as resposta:
            corpo = resposta.read().decode("utf-8")
    except UnicodeDecodeError as erro:
        raise RuntimeError(f"A API respondeu com conteúdo que não está em UTF-8 ({metodo}).") from erro
    except HTTPError as erro:
        detalhe = erro.read().decode("utf-8", "replace").strip()
        raise RuntimeError(
            f"Falha HTTP {erro.code} na API ({metodo}): {detalhe or erro.reason}"
        ) from erro
    except (URLError, TimeoutError) as erro:
        raise RuntimeError(f"Falha de conexão com a API ({metodo}): {erro}") from erro

    try:
        resposta_api = json.loads(corpo)
    except json.JSONDecodeError as erro:
        raise RuntimeError(f"Resposta inválida da API ({metodo}): {corpo}") from erro
    if not isinstance(resposta_api, dict):
        raise RuntimeError(f"Resposta inválida da API ({metodo}): objeto esperado.")
    if "error" in resposta_api:
        erro = resposta_api["error"]
        detalhe = erro.get("data", erro) if isinstance(erro, dict) else erro
        raise RuntimeError(f"Falha na API ({metodo}): {detalhe}")
    if "result" not in resposta_api:
        raise RuntimeError(f"A resposta da API ({metodo}) não contém result.")
    return resposta_api["result"]


def obter_unico(url, metodo, parametros, token, descricao):
    resultados = api(url, metodo, parametros, token)
    if len(resultados) != 1:
        raise RuntimeError(
            f"Esperava encontrar exatamente {descricao}; encontrei {len(resultados)}."
        )
    return resultados[0]


def obter_host(url, nome, token):
    return obter_unico(
        url,
        "host.get",
        {"filter": {"host": [nome]}, "output": ["hostid", "host"]},
        token,
        f"o host '{nome}'",
    )


def validar_item(url, hostid, host, chave, token):
    item = obter_unico(
        url,
        "item.get",
        {
            "hostids": [hostid],
            "filter": {"key_": [chave]},
            "output": ["itemid", "key_", "name", "status", "value_type"],
        },
        token,
        f"o item '{chave}' no host '{host}'",
    )
    if str(item["status"]) != "0":
        raise RuntimeError(f"O item '{chave}' do host '{host}' está desabilitado.")
    if str(item["value_type"]) not in ("0", "3"):
        raise RuntimeError(
            f"O item '{chave}' do host '{host}' não é numérico; não pode ser usado no trigger."
        )
    return item


def preparar_triggers(url, token):
    definicoes = [
        {
            "host": "Internet-monitor",
            "chave": "internet.download",
            "nome": "Internet: download abaixo de 450 Mbps por 30 minutos",
            "expressao": "avg(/Internet-monitor/internet.download,30m)<450",
        },
        {
            "host": "Zabbix server",
            "chave": "system.cpu.util",
            "nome": "Servidor Linux: CPU acima de 85% por 5 minutos",
            "expressao": "avg(/Zabbix server/system.cpu.util,5m)>85",
        },
        {
            "host": "Zabbix server",
            "chave": "vm.memory.util",
            "nome": "Servidor Linux: memória acima de 90% por 5 minutos",
            "expressao": "avg(/Zabbix server/vm.memory.util,5m)>90",
        },
        {
            "host": "NOTE-ZVF8",
            "chave": "system.cpu.util",
            "nome": "Windows NOTE-ZVF8: CPU acima de 85% por 5 minutos",
            "expressao": "avg(/NOTE-ZVF8/system.cpu.util,5m)>85",
        },
        {
            "host": "NOTE-ZVF8",
            "chave": "vm.memory.size[pused]",
            "nome": "Windows NOTE-ZVF8: memória acima de 90% por 5 minutos",
            "expressao": "avg(/NOTE-ZVF8/vm.memory.size[pused],5m)>90",
        },
    ]

    preparados = []
    for definicao in definicoes:
        host = obter_host(url, definicao["host"], token)
        validar_item(url, host["hostid"], host["host"], definicao["chave"], token)
        existentes = api(
            url,
            "trigger.get",
            {
                "hostids": [host["hostid"]],
                "filter": {"description": [definicao["nome"]]},
                "output": ["triggerid", "description", "expression", "status"],
            },
            token,
        )
        if len(existentes) > 1:
            raise RuntimeError(f"Há triggers duplicados com o nome '{definicao['nome']}'.")
        definicao["hostid"] = host["hostid"]
        definicao["trigger"] = existentes[0] if existentes else None
        if existentes and existentes[0]["expression"] != definicao["expressao"]:
            print(
                f"Aviso: a API retornou outra representação para o trigger "
                f"'{definicao['nome']}': {existentes[0]['expression']}. "
                "Ele será reutilizado sem alterações."
            )
        preparados.append(definicao)
    return preparados


def obter_telegram(url, token):
    media_types = api(
        url,
        "mediatype.get",
        {
            "filter": {"name": ["Telegram"]},
            "output": ["mediatypeid", "name", "status", "parameters"],
        },
        token,
    )
    media_type = next((item for item in media_types if item["name"] == "Telegram"), None)
    if not media_type:
        raise RuntimeError("Não encontrei o tipo de mídia Telegram.")

    parametros = {
        item["name"]: item.get("value", "")
        for item in media_type.get("parameters", [])
    }
    token_bot = parametros.get("api_token", "")
    if not token_bot or token_bot.startswith("<"):
        raise RuntimeError("O parâmetro api_token do tipo Telegram não está configurado.")
    if parametros.get("api_parse_mode") not in ("html", "markdown", "markdownv2"):
        raise RuntimeError("Configure api_parse_mode no tipo de mídia Telegram.")

    return media_type


def habilitar_telegram(url, media_type, token):
    if str(media_type["status"]) != "0":
        api(
            url,
            "mediatype.update",
            {"mediatypeid": media_type["mediatypeid"], "status": 0},
            token,
        )
        print("Tipo de mídia Telegram habilitado.")


def obter_usuario(url, nome, token):
    return obter_unico(
        url,
        "user.get",
        {
            "filter": {"username": [nome]},
            "output": ["userid", "username"],
            "selectMedias": "extend",
        },
        token,
        f"o usuário Zabbix '{nome}'",
    )


def atualizar_midia_usuario(url, usuario, mediatypeid, chat_id, token):
    midias = []
    encontrou_telegram = False
    alteracoes = False

    for midia in usuario.get("medias", []):
        if str(midia.get("provisioned", "0")) == "1":
            continue
        atualizada = {
            chave: midia[chave]
            for chave in ("mediaid", "mediatypeid", "sendto", "active", "severity", "period")
            if chave in midia
        }
        if str(midia.get("mediatypeid")) == str(mediatypeid):
            encontrou_telegram = True
            nova = {
                **atualizada,
                "mediatypeid": str(mediatypeid),
                "sendto": chat_id,
                "active": 0,
                "severity": 63,
                "period": "1-7,00:00-24:00",
            }
            if any(
                str(nova.get(chave)) != str(atualizada.get(chave))
                for chave in ("sendto", "active", "severity", "period")
            ):
                alteracoes = True
            midias.append(nova)
        else:
            midias.append(atualizada)

    if not encontrou_telegram:
        midias.append({
            "mediatypeid": str(mediatypeid),
            "sendto": chat_id,
            "active": 0,
            "severity": 63,
            "period": "1-7,00:00-24:00",
        })
        alteracoes = True

    if alteracoes:
        api(
            url,
            "user.update",
            {"userid": usuario["userid"], "medias": midias},
            token,
        )
        print(f"Mídia Telegram configurada para o usuário {usuario['username']}.")
    else:
        print(f"Mídia Telegram já está configurada para {usuario['username']}.")


def garantir_trigger(url, definicao, token):
    existente = definicao["trigger"]
    if existente:
        print(f"Trigger já existe: {definicao['nome']}")
        return existente["triggerid"]

    resultado = api(
        url,
        "trigger.create",
        [{
            "description": definicao["nome"],
            "expression": definicao["expressao"],
            "priority": 3,
            "status": 0,
            "comments": "Alerta criado pelo configurador de notificações Telegram.",
        }],
        token,
    )
    triggerid = resultado["triggerids"][0]
    print(f"Trigger criado: {definicao['nome']}")
    return triggerid


def criar_ou_atualizar_acao(url, triggerids, usuario, mediatypeid, token):
    assunto_problema = "🚨 Zabbix: {EVENT.NAME}"
    mensagem_problema = (
        "🚨 PROBLEMA\n"
        "Alerta: {EVENT.NAME}\n"
        "Host: {HOST.NAME}\n"
        "Severidade: {EVENT.SEVERITY}\n"
        "Detectado em: {EVENT.DATE} às {EVENT.TIME}\n"
        "Último valor: {ITEM.LASTVALUE}"
    )
    assunto_recuperacao = "✅ Resolvido: {EVENT.NAME}"
    mensagem_recuperacao = (
        "✅ PROBLEMA RESOLVIDO\n"
        "Alerta: {EVENT.NAME}\n"
        "Host: {HOST.NAME}\n"
        "Severidade: {EVENT.SEVERITY}\n"
        "Recuperado em: {EVENT.RECOVERY.DATE} às {EVENT.RECOVERY.TIME}\n"
        "Duração: {EVENT.DURATION}"
    )

    def operacao(assunto, mensagem, incluir_etapas=False):
        resultado = {
            "operationtype": 0,
            "opmessage_usr": [{"userid": usuario["userid"]}],
            "opmessage": {
                "default_msg": 0,
                "mediatypeid": str(mediatypeid),
                "subject": assunto,
                "message": mensagem,
            },
        }
        if incluir_etapas:
            resultado["esc_step_from"] = 1
            resultado["esc_step_to"] = 1
        return resultado

    parametros = {
        "name": NOME_ACAO,
        "eventsource": 0,
        "status": 0,
        "esc_period": "1h",
        "filter": {
            "evaltype": 2,
            "conditions": [
                {"conditiontype": 2, "operator": 0, "value": str(triggerid)}
                for triggerid in triggerids
            ],
        },
        "operations": [operacao(assunto_problema, mensagem_problema, incluir_etapas=True)],
        "recovery_operations": [operacao(assunto_recuperacao, mensagem_recuperacao)],
    }

    existentes = api(
        url,
        "action.get",
        {"filter": {"name": [NOME_ACAO]}, "output": ["actionid"]},
        token,
    )
    if existentes:
        parametros["actionid"] = existentes[0]["actionid"]
        api(url, "action.update", parametros, token)
        print("Ação Telegram atualizada.")
    else:
        api(url, "action.create", parametros, token)
        print("Ação Telegram criada para problemas e recuperações.")


def principal():
    url = os.getenv("ZABBIX_API_URL") or input(
        f"URL da API Zabbix [{URL_PADRAO}]: "
    ).strip() or URL_PADRAO
    usuario_api = os.getenv("ZABBIX_USER") or input(
        f"Usuário da API [{USUARIO_PADRAO}]: "
    ).strip() or USUARIO_PADRAO
    senha = getpass.getpass(f"Senha do usuário {usuario_api}: ")
    usuario_destino = input(
        f"Usuário Zabbix que receberá o Telegram [{USUARIO_DESTINO_PADRAO}]: "
    ).strip() or USUARIO_DESTINO_PADRAO
    chat_id = input("Chat ID Telegram: ").strip()
    if not chat_id:
        raise RuntimeError("Informe o Chat ID do Telegram.")
    if not re.fullmatch(r"-?\d+", chat_id):
        raise RuntimeError("O Chat ID deve ser numérico; para grupos, pode ser negativo.")

    token = api(
        url,
        "user.login",
        {"username": usuario_api, "password": senha},
    )
    try:
        media_type = obter_telegram(url, token)
        usuario = obter_usuario(url, usuario_destino, token)
        triggers = preparar_triggers(url, token)

        print("\nSerão configurados estes alertas:")
        for trigger in triggers:
            print(f"- {trigger['nome']}")
        print("- Internet lenta: média de 30 min abaixo de 450 Mbps.")
        print("- CPU alta: acima de 85% por 5 min.")
        print("- Memória alta: acima de 90% por 5 min.")
        print("A temperatura não será configurada: não há itens de sensor nos hosts.")
        confirmacao = input("\nAplicar a configuração? [s/N]: ").strip().lower()
        if confirmacao not in ("s", "sim"):
            print("Nenhuma alteração aplicada.")
            return

        habilitar_telegram(url, media_type, token)
        atualizar_midia_usuario(
            url, usuario, media_type["mediatypeid"], chat_id, token
        )
        triggerids = [
            garantir_trigger(url, trigger, token)
            for trigger in triggers
        ]
        criar_ou_atualizar_acao(
            url, triggerids, usuario, media_type["mediatypeid"], token
        )
        print(
            "\nConcluído. As mensagens de problema e recuperação serão enviadas "
            "em português pelo Telegram."
        )
    finally:
        api(url, "user.logout", [], token)


if __name__ == "__main__":
    try:
        principal()
    except RuntimeError as erro:
        print(f"ERRO: {erro}", file=sys.stderr)
        sys.exit(1)
