#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Monitora internet e envia os resultados para o Zabbix via trapper.

Configuração por variáveis de ambiente:
  ZABBIX_SERVER   IP ou nome do Zabbix Server, sem porta (obrigatório)
  ZABBIX_API_URL  URL completa da API (padrão: http://<servidor>:8080/api_jsonrpc.php)
  ZABBIX_USER     Usuário da API (padrão: Admin)
  ZABBIX_PASSWORD Senha da API (se omitida, será solicitada ao configurar)
  INTERVALO       Intervalo entre medições, em segundos (padrão: 300)
"""

import argparse
import getpass
import json
import math
import os
import re
import shutil
import socket
import struct
import subprocess
import time
from urllib.error import HTTPError, URLError
import urllib.request


def api(zabbix_url, metodo, parametros, token=None):
    """Executa uma chamada na API JSON-RPC do Zabbix."""
    payload = {"jsonrpc": "2.0", "method": metodo, "params": parametros, "id": 1}
    cabecalhos = {"Content-Type": "application/json-rpc"}
    if token:
        cabecalhos["Authorization"] = f"Bearer {token}"

    requisicao = urllib.request.Request(
        zabbix_url,
        data=json.dumps(payload).encode("utf-8"),
        headers=cabecalhos,
    )
    try:
        with urllib.request.urlopen(requisicao, timeout=30) as resposta:
            corpo = resposta.read().decode("utf-8")
    except HTTPError as erro:
        detalhe = erro.read().decode("utf-8", "replace").strip()
        raise RuntimeError(
            f"Falha HTTP {erro.code} na API Zabbix ({metodo}): "
            f"{detalhe or erro.reason}"
        ) from erro
    except (URLError, TimeoutError) as erro:
        raise RuntimeError(f"Falha de conexão com a API Zabbix ({metodo}): {erro}") from erro

    try:
        dados = json.loads(corpo)
    except (json.JSONDecodeError, UnicodeDecodeError) as erro:
        raise RuntimeError(f"Resposta inválida da API Zabbix ({metodo}): {corpo}") from erro
    if not isinstance(dados, dict):
        raise RuntimeError(f"Resposta inválida da API Zabbix ({metodo}): objeto esperado.")
    if "error" in dados:
        erro = dados["error"]
        detalhe = erro.get("data", erro) if isinstance(erro, dict) else erro
        raise RuntimeError(f"Falha na API Zabbix ({metodo}): {detalhe}")
    if "result" not in dados:
        raise RuntimeError(f"Resposta da API Zabbix ({metodo}) não contém o campo result.")
    return dados["result"]


def receber_exatamente(conexao, tamanho):
    """Lê a quantidade solicitada de bytes, mesmo que o socket entregue fragmentos."""
    dados = bytearray()
    while len(dados) < tamanho:
        bloco = conexao.recv(tamanho - len(dados))
        if not bloco:
            raise RuntimeError("Conexão encerrada antes de receber a resposta completa do Zabbix.")
        dados.extend(bloco)
    return bytes(dados)


def medir_ping(host, porta=53, amostras=5):
    """Mede latência, jitter e perda usando conexão TCP."""
    tempos = []
    perdas = 0

    for _ in range(amostras):
        inicio = time.perf_counter()
        try:
            with socket.create_connection((host, porta), timeout=2):
                tempos.append((time.perf_counter() - inicio) * 1000)
        except OSError:
            perdas += 1
        time.sleep(0.1)

    if not tempos:
        return None, None, 100.0

    media = sum(tempos) / len(tempos)
    jitter = sum(abs(tempo - media) for tempo in tempos) / len(tempos)
    perda = perdas / amostras * 100
    return round(media, 1), round(jitter, 1), round(perda, 1)


def medir_velocidade():
    """Retorna download e upload obtidos pelo speedtest-cli."""
    if not shutil.which("speedtest-cli"):
        print("AVISO: speedtest-cli não está instalado; medição de velocidade omitida.")
        return None, None
    try:
        saida = subprocess.check_output(
            ["speedtest-cli", "--simple"], text=True, timeout=180
        )
        download = upload = None
        for linha in saida.splitlines():
            if linha.startswith("Download:"):
                download = round(float(linha.split()[1]), 1)
            elif linha.startswith("Upload:"):
                upload = round(float(linha.split()[1]), 1)
        return download, upload
    except (OSError, subprocess.SubprocessError, ValueError, IndexError) as erro:
        print(f"AVISO: medição de velocidade falhou: {erro}")
        return None, None


def detectar_conexoes():
    """Detecta interfaces com rota IPv4 padrão e tenta identificar o provedor.

    O Linux não expõe o nome comercial da operadora na configuração da interface.
    A identificação do provedor consulta ipinfo.io uma vez por interface, vinculando
    a consulta à interface quando curl oferece suporte a --interface.
    """
    if not shutil.which("ip"):
        print("AVISO: o comando ip não está instalado; não foi possível enumerar conexões.")
        return []
    try:
        rotas = json.loads(subprocess.check_output(
            ["ip", "-j", "route", "show", "default"], text=True, timeout=10
        ))
        enderecos = json.loads(subprocess.check_output(
            ["ip", "-j", "-4", "addr", "show"], text=True, timeout=10
        ))
    except (OSError, subprocess.SubprocessError, json.JSONDecodeError) as erro:
        print(f"AVISO: não foi possível ler as rotas e interfaces: {erro}")
        return []

    por_interface = {}
    for interface in enderecos:
        ifname = interface.get("ifname")
        if not ifname or ifname == "lo":
            continue
        for info in interface.get("addr_info", []):
            if info.get("family") == "inet" and info.get("scope") == "global":
                por_interface[ifname] = info.get("local")
                break

    conexoes = []
    for rota in rotas:
        interface = rota.get("dev")
        if not interface or interface in {item["interface"] for item in conexoes}:
            continue
        conexao = {"interface": interface, "gateway": rota.get("gateway"),
                   "ip_local": rota.get("prefsrc") or por_interface.get(interface),
                   "operadora": "não identificada"}
        if shutil.which("curl"):
            comando = ["curl", "--fail", "--silent", "--show-error", "--max-time", "10",
                       "--interface", interface, "https://ipinfo.io/json"]
            try:
                resposta = json.loads(subprocess.check_output(
                    comando, text=True, stderr=subprocess.DEVNULL, timeout=12
                ))
                organizacao = resposta.get("org") or resposta.get("company", {}).get("name")
                if organizacao:
                    conexao["operadora"] = organizacao
            except (OSError, subprocess.SubprocessError, json.JSONDecodeError, AttributeError):
                pass
        conexoes.append(conexao)

    if not conexoes:
        print("AVISO: nenhuma rota IPv4 padrão foi encontrada.")
    else:
        print("Conexões de saída detectadas (rotas IPv4 padrão):")
        for conexao in conexoes:
            print(f"- {conexao['interface']}: {conexao['operadora']}"
                  f" (IP local {conexao['ip_local'] or 'indisponível'})")
        if len(conexoes) > 1:
            print("AVISO: mais de uma rota foi encontrada. As medições atuais usam a rota "
                  "escolhida pelo sistema; para medir cada operadora separadamente, "
                  "configure roteamento por política no Linux.")
        print("A identificação comercial usa ipinfo.io e compartilha o IP público da "
              "interface consultada com esse serviço.")
    return conexoes


def enviar_trapper(servidor, nome_host, chave, valor):
    """Envia uma métrica ao Zabbix pelo protocolo trapper da porta 10051."""
    if valor is None:
        return

    dados = {
        "request": "sender data",
        "data": [{"host": nome_host, "key": chave, "value": str(valor)}],
    }
    corpo = json.dumps(dados).encode("utf-8")
    cabecalho = b"ZBXD\x01" + struct.pack("<Q", len(corpo))

    with socket.create_connection((servidor, 10051), timeout=5) as conexao:
        conexao.sendall(cabecalho + corpo)
        cabecalho_resposta = receber_exatamente(conexao, 13)
        if cabecalho_resposta[:5] != b"ZBXD\x01":
            raise RuntimeError(f"Cabeçalho inválido na resposta do Zabbix ao enviar {chave}.")
        tamanho_resposta = struct.unpack("<Q", cabecalho_resposta[5:])[0]
        if tamanho_resposta > 1024 * 1024:
            raise RuntimeError("Resposta do Zabbix excede o limite de 1 MiB.")
        corpo_resposta = receber_exatamente(conexao, tamanho_resposta)
        try:
            resultado = json.loads(corpo_resposta.decode("utf-8"))
        except (json.JSONDecodeError, UnicodeDecodeError) as erro:
            raise RuntimeError(f"Resposta inválida do Zabbix ao enviar {chave}.") from erro
        if not isinstance(resultado, dict):
            raise RuntimeError(f"Resposta inválida do Zabbix ao enviar {chave}: objeto esperado.")
        info = resultado.get("info", "")
        if not isinstance(info, str):
            raise RuntimeError(f"Resposta inválida do Zabbix ao enviar {chave}: campo info inválido.")
        processados = re.search(r"(?:^|;\s*)processed:\s*(\d+)", info)
        falhas = re.search(r"(?:^|;\s*)failed:\s*(\d+)", info)
        if (
            resultado.get("response") != "success"
            or not processados
            or int(processados.group(1)) != 1
            or not falhas
            or int(falhas.group(1)) != 0
        ):
            raise RuntimeError(f"O Zabbix rejeitou {chave}: {info}")


def criar_configuracao(zabbix_url, servidor, token, nome_host, velocidade_contratada):
    """Cria o grupo, o host e os itens trapper caso não existam."""
    grupos = api(zabbix_url, "hostgroup.get", {"filter": {"name": ["Internet"]}}, token)
    if grupos:
        groupid = grupos[0]["groupid"]
    else:
        groupid = api(
            zabbix_url, "hostgroup.create", {"name": "Internet"}, token
        )["groupids"][0]

    hosts = api(
        zabbix_url,
        "host.get",
        {"filter": {"host": [nome_host]}, "output": ["hostid"]},
        token,
    )
    if hosts:
        hostid = hosts[0]["hostid"]
    else:
        hostid = api(zabbix_url, "host.create", {
            "host": nome_host,
            "name": nome_host,
            "groups": [{"groupid": groupid}],
            "status": 0,
        }, token)["hostids"][0]

    itens = [
        ("Latência média", "internet.latencia.media", 0, "ms"),
        ("Jitter", "internet.jitter", 0, "ms"),
        ("Perda de pacotes", "internet.perda", 0, "%"),
        ("Download medido", "internet.download", 0, "Mbps"),
        ("Upload medido", "internet.upload", 0, "Mbps"),
        ("Velocidade contratada", "internet.download.contratado", 0, "Mbps"),
        ("Cumprimento do plano", "internet.cumprimento", 0, "%"),
        ("Qualidade da conexão", "internet.qualidade", 0, "%"),
        ("Status da conexão", "internet.status", 1, ""),
    ]

    for nome, chave, tipo, unidade in itens:
        existentes = api(zabbix_url, "item.get",
                         {"hostids": hostid, "filter": {"key_": chave}}, token)
        if existentes:
            continue
        api(zabbix_url, "item.create", {
            "name": nome,
            "key_": chave,
            "hostid": hostid,
            "type": 2,
            "value_type": tipo,
            "units": unidade,
            "history": "31d",
            "trends": "365d" if tipo in (0, 3) else "0",
            "status": 0,
        }, token)

    if velocidade_contratada:
        enviar_trapper(servidor, nome_host, "internet.download.contratado", velocidade_contratada)


def principal():
    parser = argparse.ArgumentParser(description="Monitoramento de internet para Zabbix")
    parser.add_argument("--configurar", action="store_true",
                        help="cria o grupo, o host e os itens no Zabbix")
    parser.add_argument("--configurar-apenas", action="store_true",
                        help="cria o grupo, o host e os itens e encerra")
    parser.add_argument("--velocidade", type=float, default=900.0,
                        help="velocidade contratada em Mbps")
    argumentos = parser.parse_args()
    if not math.isfinite(argumentos.velocidade) or argumentos.velocidade <= 0:
        parser.error("--velocidade deve ser um número finito maior que zero.")

    servidor = os.getenv("ZABBIX_SERVER")
    if not servidor:
        servidor = input("Endereço do Zabbix Server: ").strip()
    try:
        intervalo = int(os.getenv("INTERVALO", "300"))
    except ValueError:
        parser.error("INTERVALO deve ser um número inteiro de segundos.")
    if intervalo <= 0:
        parser.error("INTERVALO deve ser maior que zero.")
    nome_host = os.getenv("ZABBIX_HOST", "Internet-monitor")
    detectar_conexoes()
    if argumentos.configurar or argumentos.configurar_apenas:
        usuario = os.getenv("ZABBIX_USER", "Admin")
        senha = os.getenv("ZABBIX_PASSWORD")
        if senha is None:
            senha = getpass.getpass(f"Senha do usuário {usuario}: ")
        zabbix_url = os.getenv(
            "ZABBIX_API_URL",
            f"http://{servidor}:8080/api_jsonrpc.php",
        )
        token = api(zabbix_url, "user.login",
                    {"username": usuario, "password": senha})
        criar_configuracao(zabbix_url, servidor, token, nome_host, argumentos.velocidade)
        api(zabbix_url, "user.logout", [], token)
        if argumentos.configurar_apenas:
            print(f"Configuração criada para {nome_host}.")
            return

    print(f"Monitoramento iniciado. Intervalo: {intervalo // 60} minutos.")
    try:
        while True:
            inicio_ciclo = time.monotonic()
            latencias, jitters, perdas = [], [], []
            for nome, destino in (("Google DNS", "8.8.8.8"), ("Cloudflare DNS", "1.1.1.1")):
                latencia, jitter, perda = medir_ping(destino)
                if latencia is not None:
                    latencias.append(latencia)
                if jitter is not None:
                    jitters.append(jitter)
                perdas.append(perda)
                latencia_texto = f"{latencia} ms" if latencia is not None else "indisponível"
                jitter_texto = f"{jitter} ms" if jitter is not None else "indisponível"
                print(f"{nome}: latência {latencia_texto} | jitter {jitter_texto} | perda {perda}%")

            latencia_media = round(sum(latencias) / len(latencias), 1) if latencias else None
            jitter_medio = round(sum(jitters) / len(jitters), 1) if jitters else None
            perda_media = round(sum(perdas) / len(perdas), 1)
            download, upload = medir_velocidade()
            cumprimento = round(download / argumentos.velocidade * 100, 1) if download is not None else None

            nota = [max(0, 100 - perda_media * 10)]
            if latencia_media is not None:
                nota.append(max(0, 100 - latencia_media))
            if jitter_medio is not None:
                nota.append(max(0, 100 - jitter_medio * 2))
            if cumprimento is not None:
                nota.append(min(100, cumprimento))
            qualidade = round(sum(nota) / len(nota))
            if qualidade >= 90:
                status = "EXCELENTE"
            elif qualidade >= 75:
                status = "BOA"
            elif qualidade >= 60:
                status = "INSTAVEL"
            else:
                status = "RUIM"

            metricas = {
                "internet.latencia.media": latencia_media,
                "internet.jitter": jitter_medio,
                "internet.perda": perda_media,
                "internet.download": download,
                "internet.upload": upload,
                "internet.download.contratado": argumentos.velocidade,
                "internet.cumprimento": cumprimento,
                "internet.qualidade": qualidade,
                "internet.status": status,
            }
            for chave, valor in metricas.items():
                enviar_trapper(servidor, nome_host, chave, valor)

            print(f"Qualidade: {qualidade}/100 - {status}")
            tempo_restante = intervalo - (time.monotonic() - inicio_ciclo)
            time.sleep(max(0, tempo_restante))
    except KeyboardInterrupt:
        print("\nMonitoramento encerrado.")


if __name__ == "__main__":
    principal()
