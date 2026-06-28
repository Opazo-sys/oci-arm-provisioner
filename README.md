# oci-arm-provisioner

Script de provisionamento automatizado com retry para instâncias **ARM
(A1.Flex)** no tier Always Free da Oracle Cloud Infrastructure (OCI),
contornando o erro `Out of host capacity` de forma resiliente e com log
estruturado.

## 🚧 Desafio enfrentado

Durante o provisionamento de uma VM para um projeto pessoal, identifiquei
que a Oracle Cloud limita a capacidade disponível de instâncias **ARM
(A1.Flex)** por região/AD no tier Always Free. Isso resulta no erro
`Out of host capacity` ao tentar criar a instância — especialmente em
horários de pico, quando muitos usuários competem pela mesma capacidade
gratuita.

## ✅ Solução

Em vez de tentar manualmente a cada poucos minutos (ou desistir e usar uma
shape menor), construí este script em Bash + OCI CLI que:

- Tenta criar a instância em intervalos com **backoff exponencial** (espera
  inicial configurável, dobrando a cada falha por capacidade até um teto
  máximo) — evita martelar a API da Oracle e se adapta sozinho a janelas de
  congestionamento mais longas
- Loga cada tentativa com timestamp (sucesso, falha por capacidade, ou erro)
- **Distingue** falta de capacidade (continua tentando) de outros erros como
  credencial inválida ou OCID errado (interrompe e alerta, já que retry não
  resolve erro de configuração)
- Envia notificação via webhook quando a instância é criada com sucesso
  (ou quando falha definitivamente)

## Por que isso importa

Capacity constraints não são exclusividade do Free Tier — acontecem em
qualquer cloud, inclusive em ambientes corporativos com quotas ou
auto-scaling mal dimensionado. Construir uma solução de retry resiliente
em vez de um workaround manual foi uma forma de transformar uma limitação
de infraestrutura em uma peça real de automação:

| Workaround manual | Automação com retry |
|---|---|
| Exige acompanhamento ativo | Roda sozinho, em background |
| Não deixa rastro | Log estruturado de cada tentativa |
| Não escala pra outros cenários | Pode evoluir (ex: rotação entre ADs) |
| Sem visibilidade de falha | Notificação automática de sucesso/erro |

## Pré-requisitos

- [OCI CLI](https://docs.oracle.com/en-us/iaas/Content/API/Concepts/cliconcepts.htm) instalada e configurada (`oci setup config`)
- [`jq`](https://jqlang.github.io/jq/) instalado (parseia a saída JSON da CLI)
- `curl` (opcional — só necessário se for usar notificação via webhook)
- Uma conta OCI com:
  - Compartment ID
  - Availability Domain
  - Subnet ID
  - Image ID (imagem ARM compatível, ex: Ubuntu/Oracle Linux para A1.Flex)
  - Chave SSH pública

## Como configurar

Defina as variáveis de ambiente antes de rodar (ou exporte via `.env`):

```bash
export COMPARTMENT_ID="ocid1.compartment.oc1..xxxxxxxx"
export AVAILABILITY_DOMAIN="xxxxxxxx-AD-1"
export SHAPE="VM.Standard.A1.Flex"
export SHAPE_OCPUS=2
export SHAPE_MEMORY_GB=12
export IMAGE_ID="ocid1.image.oc1..xxxxxxxx"
export SUBNET_ID="ocid1.subnet.oc1..xxxxxxxx"
export SSH_PUBLIC_KEY_PATH="$HOME/.ssh/id_rsa.pub"
export DISPLAY_NAME="minha-vm"

# Opcional
export MAX_ATTEMPTS=0                  # 0 = tenta para sempre
export INITIAL_RETRY_SECONDS=60        # espera da 1ª tentativa
export MAX_BACKOFF_SECONDS=3600        # teto de espera (backoff exponencial): 1 hora
export WEBHOOK_URL="https://discord.com/api/webhooks/xxxx"
export LOG_FILE="./oci_provision_retry.log"
```

> 💡 Dica: salve essas variáveis num arquivo `.env` (não versionado) e
> rode `source .env` antes do script, ou adapte para usar `direnv`.

## Como usar

```bash
git clone https://github.com/seu-usuario/oci-arm-provisioner.git
cd oci-arm-provisioner
chmod +x oci_provision_retry.sh

# Rodar em foreground
./oci_provision_retry.sh

# Ou em background, já que pode demorar horas
nohup ./oci_provision_retry.sh > /dev/null 2>&1 &

# Acompanhar o log em tempo real
tail -f oci_provision_retry.log
```

## Possíveis evoluções

- [ ] Rotação automática entre múltiplos Availability Domains (AD-1, AD-2, AD-3)
- [ ] Suporte a múltiplas regiões na mesma execução
- [ ] Bot de notificação dedicado (Telegram) em vez de webhook genérico
- [x] Backoff exponencial no intervalo de retry em vez de intervalo fixo
- [ ] Containerizar o script para rodar como job agendado (cron/systemd timer)
- [ ] Exportar métricas de tentativas para Prometheus/Zabbix

## Licença

MIT
