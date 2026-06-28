#!/usr/bin/env bash
#
# oci_provision_retry.sh
#
# Provisionamento automatizado de instância OCI (Oracle Cloud) com retry.
#
# Contexto:
#   O tier Always Free da OCI limita a capacidade de instâncias ARM (A1.Flex)
#   por região/AD, e é comum receber o erro "Out of Capacity" ao tentar
#   criar a instância pela primeira vez. Esse script automatiza tentativas
#   sucessivas até conseguir provisionar, com log e notificação.
#
# Requisitos:
#   - OCI CLI instalada e configurada (oci setup config)
#   - jq instalado (para parsear a saída JSON da CLI)
#   - curl (opcional, só se for usar notificação via webhook)
#
# Uso:
#   1. Preencha as variáveis na seção CONFIG abaixo (ou exporte via .env)
#   2. chmod +x oci_provision_retry.sh
#   3. ./oci_provision_retry.sh
#
# Autor: Aphonsus Maximus

set -uo pipefail

# ============================================================
# CONFIG — ajuste conforme seu ambiente
# ============================================================

COMPARTMENT_ID="${COMPARTMENT_ID:-ocid1.compartment.oc1..xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx}"
AVAILABILITY_DOMAIN="${AVAILABILITY_DOMAIN:-xxxxxxxx-AD-1}"
SHAPE="${SHAPE:-VM.Standard.A1.Flex}"
SHAPE_OCPUS="${SHAPE_OCPUS:-2}"
SHAPE_MEMORY_GB="${SHAPE_MEMORY_GB:-12}"
IMAGE_ID="${IMAGE_ID:-ocid1.image.oc1..xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx}"
SUBNET_ID="${SUBNET_ID:-ocid1.subnet.oc1..xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx}"
SSH_PUBLIC_KEY_PATH="${SSH_PUBLIC_KEY_PATH:-$HOME/.ssh/id_rsa.pub}"
DISPLAY_NAME="${DISPLAY_NAME:-ai-stack-vm}"

# Controle de retry com backoff exponencial
MAX_ATTEMPTS="${MAX_ATTEMPTS:-0}"                    # 0 = tenta para sempre até conseguir
INITIAL_RETRY_SECONDS="${INITIAL_RETRY_SECONDS:-60}" # tempo de espera da 1ª tentativa
MAX_BACKOFF_SECONDS="${MAX_BACKOFF_SECONDS:-3600}"   # teto de espera: 1 hora

# Notificação (opcional). Deixe vazio para desativar.
# Funciona com qualquer webhook que aceite POST JSON simples
# (Discord, Slack incoming webhook, etc).
WEBHOOK_URL="${WEBHOOK_URL:-}"

# Arquivo de log
LOG_FILE="${LOG_FILE:-./oci_provision_retry.log}"

# ============================================================
# FUNÇÕES
# ============================================================

log() {
    local level="$1"
    shift
    local msg="$*"
    local timestamp
    timestamp="$(date '+%Y-%m-%d %H:%M:%S')"
    echo "[$timestamp] [$level] $msg" | tee -a "$LOG_FILE"
}

notify() {
    local msg="$1"
    if [[ -z "$WEBHOOK_URL" ]]; then
        return 0
    fi
    curl -s -X POST -H "Content-Type: application/json" \
        -d "{\"content\": \"$msg\"}" \
        "$WEBHOOK_URL" > /dev/null 2>&1 || \
        log "WARN" "Falha ao enviar notificação via webhook"
}

launch_instance() {
    oci compute instance launch \
        --compartment-id "$COMPARTMENT_ID" \
        --availability-domain "$AVAILABILITY_DOMAIN" \
        --shape "$SHAPE" \
        --shape-config "{\"ocpus\": $SHAPE_OCPUS, \"memoryInGBs\": $SHAPE_MEMORY_GB}" \
        --image-id "$IMAGE_ID" \
        --subnet-id "$SUBNET_ID" \
        --ssh-authorized-keys-file "$SSH_PUBLIC_KEY_PATH" \
        --display-name "$DISPLAY_NAME" \
        --assign-public-ip true \
        2>&1
}

# ============================================================
# LOOP PRINCIPAL
# ============================================================

attempt=0
current_backoff=$INITIAL_RETRY_SECONDS
log "INFO" "Iniciando provisionamento automatizado da instância '$DISPLAY_NAME'"
log "INFO" "Shape: $SHAPE | AD: $AVAILABILITY_DOMAIN | Intervalo inicial: ${INITIAL_RETRY_SECONDS}s | Teto: ${MAX_BACKOFF_SECONDS}s"

while true; do
    attempt=$((attempt + 1))

    if [[ "$MAX_ATTEMPTS" -gt 0 && "$attempt" -gt "$MAX_ATTEMPTS" ]]; then
        log "ERROR" "Número máximo de tentativas ($MAX_ATTEMPTS) atingido. Abortando."
        notify "❌ Provisionamento de '$DISPLAY_NAME' falhou após $MAX_ATTEMPTS tentativas."
        exit 1
    fi

    log "INFO" "Tentativa #$attempt..."

    output="$(launch_instance)"
    exit_code=$?

    if [[ $exit_code -eq 0 ]]; then
        instance_id="$(echo "$output" | jq -r '.data.id' 2>/dev/null)"
        log "SUCCESS" "Instância criada com sucesso! OCID: $instance_id"
        notify "✅ Instância '$DISPLAY_NAME' provisionada com sucesso após $attempt tentativa(s). OCID: $instance_id"
        exit 0
    fi

    # Verifica se o erro é especificamente de falta de capacidade.
    # Nesse caso, continuamos tentando. Qualquer outro erro (auth,
    # config errada, quota, etc.) interrompe o script, pois retry
    # não vai resolver.
    if echo "$output" | grep -qi "Out of host capacity\|OutOfCapacity\|capacity"; then
        log "WARN" "Tentativa #$attempt falhou por capacidade. Próxima tentativa em ${current_backoff}s."
        sleep "$current_backoff"

        # Dobra o tempo de espera para a próxima rodada (backoff exponencial)
        current_backoff=$(( current_backoff * 2 ))

        # Trava o tempo no limite máximo estabelecido
        if [[ "$current_backoff" -gt "$MAX_BACKOFF_SECONDS" ]]; then
            current_backoff=$MAX_BACKOFF_SECONDS
        fi

        continue
    else
        log "ERROR" "Erro inesperado (não é falta de capacidade). Abortando para revisão manual."
        log "ERROR" "Detalhe: $output"
        notify "⚠️ Erro inesperado ao provisionar '$DISPLAY_NAME'. Verifique o log."
        exit 1
    fi
done
