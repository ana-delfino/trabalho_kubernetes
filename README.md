# Jogo de Adivinhação no Kubernetes (k3d + Helm)

Reimplementação no Kubernetes da tarefa da Unidade I (Docker Compose do
[guess_game](https://github.com/ana-delfino/docker_guess_game)). O sistema roda no **k3d**, é instalado
por um **Helm chart**, usa imagens publicadas no Docker Hub e escala backend e frontend com **HPA**.

- Imagens (amd64 e arm64, sem necessidade de rebuild):
  - [`anapsdelfino/guess-game-backend:1.1.0`](https://hub.docker.com/r/anapsdelfino/guess-game-backend)
  - [`anapsdelfino/guess-game-frontend:1.1.0`](https://hub.docker.com/r/anapsdelfino/guess-game-frontend)
- Tudo que é aplicado no cluster está em [`k8s/`](k8s/).
- As escolhas seguem a [proposta de boas práticas Dia 0, Dia 1 e Dia 2](#comparação-com-a-proposta-de-boas-práticas).

## Arquitetura

```
 navegador ──► localhost:8080 ──► k3d loadbalancer ──► NodePort 30080
                                                          │
                                         Service guess-game-frontend
                                                          │
                                ┌─────────────────────────┴───────────────┐
                                │ Deployment frontend (3 a 6 réplicas)    │◄── HPA (CPU 70%)
                                │ NGINX: serve o React e faz proxy /api   │
                                └─────────────────────────┬───────────────┘
                                                          │ /api/* → :5000
                                          Service guess-game-backend (ClusterIP)
                                                          │
                                ┌─────────────────────────┴───────────────┐
                                │ Deployment backend (3 a 10 réplicas)    │◄── HPA (CPU 70%)
                                │ Flask + Gunicorn                        │
                                └─────────────────────────┬───────────────┘
                                                          │ :5432
                                          Service guess-game-postgres (headless)
                                                          │
                                ┌─────────────────────────┴───────────────┐
                                │ StatefulSet postgres (1 réplica)        │◄── CronJob de backup
                                │ PVC 1Gi (StorageClass local-path)       │    (pg_dump diário,
                                └─────────────────────────────────────────┘     PVC próprio)
```

O navegador fala só com o NGINX do frontend. O React chama `/api/...` na mesma origem, e o NGINX
repassa ao Service do backend, que distribui as requisições entre as réplicas. Por isso não há
problema de CORS nem endereço fixo do backend dentro do código do frontend.

## Componentes instalados

Ficam no namespace `guess-game`, definido em [`k8s/namespace.yaml`](k8s/namespace.yaml). Os demais
objetos são criados pelo chart [`k8s/helm/guess-game`](k8s/helm/guess-game).

| Componente | Objeto Kubernetes | Função |
|---|---|---|
| Namespace | `Namespace` `guess-game` | Isola a aplicação. O rótulo do **Pod Security Admission** em modo `restricted` faz o Kubernetes recusar Pods com root, escalada de privilégio ou capabilities |
| Banco de dados | `StatefulSet` `guess-game-postgres` | PostgreSQL 18. Guarda os jogos. Identidade estável e volume próprio |
| Disco do banco | `PersistentVolumeClaim` `data-guess-game-postgres-0` | 1 Gi pela StorageClass padrão do k3d (`local-path`). Os dados sobrevivem à recriação do Pod |
| Credenciais | `Secret` `guess-game-postgres` | Usuário, senha e nome do banco. A senha é **aleatória**, gerada na primeira instalação e mantida nos upgrades e reinstalações |
| DNS do banco | `Service` headless `guess-game-postgres` | Nome fixo para o backend conectar. Não fica acessível fora do cluster |
| Backend | `Deployment` `guess-game-backend` | API Flask servida pelo Gunicorn. Um `initContainer` espera o Postgres antes de iniciar |
| Configuração do backend | `ConfigMap` `guess-game-backend` | Tipo e endereço do banco e parâmetros do Gunicorn |
| Rede do backend | `Service` `guess-game-backend` (ClusterIP) | Balanceia as requisições entre as réplicas do backend |
| Frontend | `Deployment` `guess-game-frontend` | NGINX sem root, com o build do React |
| Configuração do NGINX | `ConfigMap` `guess-game-frontend-nginx` | Rotas do React e proxy de `/api` para o backend. Pode mudar sem reconstruir a imagem |
| Acesso externo | `Service` `guess-game-frontend` (NodePort 30080) | Porta de entrada. O k3d a expõe em `localhost:8080` |
| Autoscaling | 2 `HorizontalPodAutoscaler` | Backend de 3 a 10 réplicas e frontend de 3 a 6, com alvo de 70% de CPU. Usam o metrics-server, que já vem no k3d |
| Disponibilidade | 2 `PodDisruptionBudget` | Num `kubectl drain`, sai no máximo 1 réplica do backend e 1 do frontend por vez |
| Backup | `CronJob` `guess-game-backup` e `PVC` `guess-game-backup` | `pg_dump` compactado todo dia às 03:00 (UTC), num disco separado do banco, mantendo os 7 mais recentes |
| Isolamento de rede | 7 `NetworkPolicy` | Entrada e saída bloqueadas por padrão; libera só o DNS e o caminho frontend → backend → banco (detalhes abaixo) |
| Política de imagens | `ValidatingAdmissionPolicy` e binding | Recusa, no namespace, Pods com imagem sem versão ou com a tag `latest`. Exige Kubernetes 1.30+; em versões antigas não é instalada |
| Limites | `ResourceQuota` e `LimitRange` | Teto de CPU, memória e Pods do namespace, e valores padrão para containers sem `resources` |
| Identidade | 3 `ServiceAccount` | Uma por componente, sem token montado (nenhum Pod precisa falar com a API do Kubernetes) |
| Teste | Pod `guess-game-test` (hook `helm test`) | Cria um jogo pela API passando pelo frontend |

### Regras de rede

| Pod | Pode receber de | Pode enviar para |
|---|---|---|
| frontend | qualquer origem, porta 8080 | backend:5000 e DNS |
| backend | frontend | postgres:5432 e DNS |
| postgres | backend e backup | só DNS |
| backup | ninguém | postgres:5432 e DNS |
| qualquer outro Pod do namespace | ninguém | só DNS |

### Boas práticas aplicadas

- **Imagens com versão fixa** (`1.1.0`, `18-alpine`), nunca `latest`. Uma política de admission garante isso.
- **Containers sem root:** `runAsNonRoot`, `allowPrivilegeEscalation: false`, todas as capabilities
  removidas, `seccompProfile: RuntimeDefault`. O Pod Security Admission `restricted` garante isso.
  Backend e frontend rodam com o sistema de arquivos só leitura; o `/tmp` é um `emptyDir`.
- **`requests` e `limits`** em todos os containers. O HPA calcula a % de CPU sobre o `requests`.
- **Probes:** `startupProbe`, `readinessProbe` e `livenessProbe` no backend; readiness e liveness no
  frontend e no banco. Um Pod só recebe tráfego quando está pronto.
- **Rolling update sem indisponibilidade** (`maxUnavailable: 0`) e réplicas espalhadas entre os nós
  (`podAntiAffinity`).
- **Configuração fora da imagem:** ConfigMaps para o NGINX e o backend, e Secret para a senha.
  Uma mudança de configuração recria os Pods sozinha, por uma anotação `checksum`.
- **Senha fora do Git:** nenhuma senha está escrita no repositório.

## Pré-requisitos

Na VM do curso (OVA) ou em qualquer máquina com Docker:

- `docker`, `k3d` (v5+; testado com o v5.9 e o k3s v1.36) e `kubectl`
- `helm` (v3 ou v4; testado com o v4.3). Se não houver, instale assim:

  ```bash
  curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
  helm version
  ```

  Se não puder instalar o Helm, use a [opção B](#opção-b-sem-helm-kubectl-apply).

## Instalação

### 1. Clonar o repositório

```bash
git clone https://github.com/ana-delfino/trabalho_kubernetes.git
cd trabalho_kubernetes
```

### 2. Criar o cluster k3d

Um servidor e dois agentes. A opção `-p` liga a porta 8080 da máquina ao NodePort 30080 do frontend:

```bash
k3d cluster create guess-game --agents 2 -p "8080:30080@loadbalancer"
kubectl get nodes            # 3 nós Ready
```

> Se a porta 8080 estiver ocupada, troque só o primeiro número (ex.: `-p "8090:30080@loadbalancer"`)
> e acesse essa porta.

### 3. Criar o namespace

```bash
kubectl apply -f k8s/namespace.yaml
```

> Logo depois de criar o cluster, o `kubectl` pode mostrar avisos
> `couldn't get resource list for metrics.k8s.io/v1beta1` enquanto o metrics-server inicia. Eles
> podem ser ignorados: o namespace é criado do mesmo jeito.

### 4. Instalar a aplicação

#### Opção A: com Helm (recomendada)

```bash
helm upgrade --install guess-game k8s/helm/guess-game --namespace guess-game
```

A senha do banco é gerada sozinha. Para escolher uma, acrescente `--set postgres.auth.password=SuaSenha`.

#### Opção B: sem Helm (kubectl apply)

Os arquivos em [`k8s/manifests/`](k8s/manifests/) são o mesmo chart já renderizado. Como a senha não
fica no repositório, crie o Secret antes:

```bash
kubectl create secret generic guess-game-postgres -n guess-game \
  --from-literal=POSTGRES_USER=postgres \
  --from-literal=POSTGRES_DB=postgres \
  --from-literal=POSTGRES_PASSWORD="$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 24)"

kubectl apply -f k8s/manifests/guess-game.yaml
kubectl apply -f k8s/manifests/image-policy.yaml   # política de imagens (Kubernetes 1.30+)
```

### 5. Aguardar os Pods

```bash
kubectl get pods -n guess-game -w
```

Espere 1 Postgres, 3 backends e 3 frontends em `Running` e `READY 1/1` (cerca de 1 a 2 minutos na
primeira vez, por causa do download das imagens). Saia com `Ctrl+C`.

> O PVC `guess-game-backup` fica em `Pending` até o primeiro backup rodar. É normal: a StorageClass
> `local-path` só cria o disco quando um Pod o usa.

### 6. Acessar

Abra **http://localhost:8080**.

1. Em **Maker**, digite uma senha e envie. Guarde o `game-id`.
2. Em **Breaker**, informe o `game-id` e tente adivinhar.

Pela linha de comando:

```bash
curl -X POST -H 'Content-Type: application/json' -d '{"password":"kube"}' http://localhost:8080/api/create
# => {"game_id":"abc12345"}
curl -X POST -H 'Content-Type: application/json' -d '{"guess":"kube"}' http://localhost:8080/api/guess/abc12345
# => {"result":"Correct"}
```

Com Helm, há também o teste automático:

```bash
helm test guess-game -n guess-game
```

#### Alternativa: port-forward

Se o cluster foi criado sem a opção `-p`:

```bash
kubectl port-forward -n guess-game svc/guess-game-frontend 8080:80
```

e acesse http://localhost:8080 enquanto o comando estiver rodando.

## Autoscaling (HPA)

O backend vai de 3 a 10 réplicas e o frontend de 3 a 6, com alvo de 70% da CPU pedida.

```bash
kubectl get hpa -n guess-game
# NAME                  REFERENCE                        TARGETS       MINPODS   MAXPODS   REPLICAS
# guess-game-backend    Deployment/guess-game-backend    cpu: 2%/70%   3         10        3
# guess-game-frontend   Deployment/guess-game-frontend   cpu: 1%/70%   3         6         3
```

> Logo após a instalação, `TARGETS` pode mostrar `<unknown>` por cerca de 1 minuto, até o
> metrics-server coletar as primeiras medidas.

### Gerar carga

Num terminal, acompanhe os HPAs:

```bash
kubectl get hpa -n guess-game -w
```

Em outro, crie um Pod (no namespace `default`) que faz requisições sem parar, passando pelo
frontend até o backend:

```bash
kubectl run carga --image=busybox:1.36 --restart=Never -- /bin/sh -c \
  'for i in $(seq 1 20); do (while true; do wget -q -O /dev/null http://guess-game-frontend.guess-game/api/health; done) & done; wait'
```

Em 1 a 2 minutos a CPU passa de 70% e o número de réplicas aumenta. No teste, o backend foi de 3
para 10 réplicas e o frontend de 3 para 6. Para encerrar a carga:

```bash
kubectl delete pod carga
```

Cerca de 1 a 2 minutos depois do fim da carga, os HPAs voltam a 3 réplicas.

## Backup e restauração

O CronJob faz o backup todo dia às 03:00 (UTC). Para rodar um agora:

```bash
kubectl create job -n guess-game --from=cronjob/guess-game-backup backup-agora
kubectl wait -n guess-game --for=condition=complete job/backup-agora --timeout=180s
kubectl logs -n guess-game job/backup-agora
# backup criado: /backup/guess-game-20261219-020206.sql.gz (4.0K)
```

Para restaurar, suba o Pod auxiliar que lê o disco de backups e envie o arquivo ao Postgres:

```bash
kubectl apply -f k8s/exemplos/ler-backup.yaml
kubectl wait -n guess-game --for=condition=Ready pod/ler-backup
kubectl exec -n guess-game ler-backup -- ls -lh /backup          # lista os backups

ARQ=$(kubectl exec -n guess-game ler-backup -- sh -c 'ls -1t /backup/*.sql.gz | head -1')   # o mais recente
kubectl exec -n guess-game ler-backup -- gunzip -c "$ARQ" \
  | kubectl exec -i -n guess-game guess-game-postgres-0 -- psql -q -U postgres -d postgres

kubectl delete pod -n guess-game ler-backup
```

O arquivo foi gerado com `--clean --if-exists`, então a restauração recria a tabela com o conteúdo do
backup. Os jogos criados depois do backup são perdidos.

## Verificações úteis

```bash
kubectl get all,pvc,networkpolicy,pdb,cronjob -n guess-game     # tudo que foi instalado
kubectl top pods -n guess-game                                  # consumo de CPU e memória
kubectl logs -n guess-game -l app.kubernetes.io/component=backend --prefix -f   # logs de todas as réplicas
```

**Balanceamento:** com o comando de logs acima rodando, faça algumas jogadas. Cada requisição aparece
no log de uma réplica diferente.

**Persistência:** crie um jogo, apague o Pod do banco e use o mesmo `game-id` depois que ele voltar.
O StatefulSet recria o Pod com o mesmo PVC, e o backend reconecta sozinho.

```bash
kubectl delete pod -n guess-game guess-game-postgres-0
kubectl get pods -n guess-game -w
```

**Isolamento de rede:** de fora do namespace, o frontend responde e o banco não:

```bash
kubectl run teste-rede --image=busybox:1.36 --restart=Never -- sh -c \
  'nc -zv -w 3 guess-game-frontend.guess-game 80; nc -zv -w 3 guess-game-postgres.guess-game 5432; echo "banco: exit=$?"'
sleep 10; kubectl logs teste-rede; kubectl delete pod teste-rede
# guess-game-frontend.guess-game (10.43.x.x:80) open
# banco: exit=1        (bloqueado pela NetworkPolicy)
```

**Admission:** o Kubernetes recusa Pods que rodam como root e imagens sem versão. O `--dry-run=server`
pergunta ao cluster sem criar nada:

```bash
kubectl apply --dry-run=server -f k8s/exemplos/pod-root.yaml
# Error ... violates PodSecurity "restricted:latest" ...
kubectl apply --dry-run=server -f k8s/exemplos/pod-sem-versao.yaml
# Error ... Toda imagem precisa de uma versão definida ...
```

**Senha gerada:**

```bash
kubectl get secret -n guess-game guess-game-postgres -o jsonpath='{.data.POSTGRES_PASSWORD}' | base64 -d; echo
```

## Atualização

As versões ficam em [`k8s/helm/guess-game/values.yaml`](k8s/helm/guess-game/values.yaml). Para
atualizar um componente, troque a tag e aplique de novo. O Deployment troca os Pods um a um, sem
parar o serviço, e a senha do banco é mantida:

```bash
helm upgrade guess-game k8s/helm/guess-game -n guess-game --set backend.image.tag=1.2.0
kubectl rollout status -n guess-game deployment/guess-game-backend
```

Para voltar à versão anterior:

```bash
helm history guess-game -n guess-game
helm rollback guess-game -n guess-game
```

Para mudar a versão **major** do Postgres (ex.: 18 → 19), é preciso migrar os dados: rode um
[backup](#backup-e-restauração) antes, troque a versão, recrie o PVC do banco e restaure.

## Remover

```bash
helm uninstall guess-game -n guess-game      # ou: kubectl delete -f k8s/manifests/
kubectl delete namespace guess-game          # apaga também os PVCs (banco e backups) e o Secret
k3d cluster delete guess-game
```

> O `helm uninstall` mantém de propósito o Secret, o PVC do banco e o PVC de backups. Assim, uma
> reinstalação encontra os mesmos dados e a mesma senha. Para apagar tudo, remova o namespace.

## Comparação com a proposta de boas práticas

O projeto aplica o que a proposta Dia 0, Dia 1 e Dia 2 recomenda e cabe num k3d local. O que depende de
infraestrutura de produção ficou de fora de propósito, e a tabela explica como seria.

| A proposta pede | Aqui | Em produção |
|---|---|---|
| Só a API acessa o banco | NetworkPolicy de entrada e de saída; DNS liberado | Igual |
| Container sem root e imagem com versão, recusados na entrada | Pod Security Admission `restricted` e ValidatingAdmissionPolicy | Igual |
| HPA com alvo de 70% no site e na API | Os dois HPAs | Igual, mais Cluster Autoscaler ou Karpenter para criar nós |
| 3 réplicas do site e da API | 3 de cada, espalhadas por nó | Espalhadas por 3 zonas (`topology.kubernetes.io/zone`) |
| PodDisruptionBudget | Backend e frontend | Igual |
| Namespace, cota e identidade por aplicação | Namespace, ResourceQuota, LimitRange e ServiceAccount sem token | Também RBAC por time |
| Chart padrão | Helm chart com versões no `values.yaml` e `helm rollback` | Aplicado por uma esteira de CI/CD a partir do Git |
| Disco por PVC, com backup | PVC `local-path` e CronJob de `pg_dump` em outro PVC | Disco do provedor ou storage da empresa, fora do nó, com snapshot e cópia fora do cluster |
| Senha em cofre | Secret com senha aleatória, fora do Git | Cofre externo (ex.: Vault ou o do provedor) |
| Banco com réplica em outra zona | 1 réplica | Réplica em outra zona ou banco gerenciado fora do cluster |
| Balanceador e Gateway API | NodePort, que o trabalho permite | Service LoadBalancer e Gateway API |
| Métricas e logs antes da primeira aplicação | Só o metrics-server | Prometheus, Grafana e coleta de logs |

## Estrutura do repositório

```
app/
  backend/                 código Flask e Dockerfile (Python 3.12 + Gunicorn, usuário 10001)
  frontend/                código React e Dockerfile (build Node 18 + nginx-unprivileged)
k8s/
  namespace.yaml           namespace com Pod Security Admission "restricted"
  helm/guess-game/         Helm chart (Chart.yaml, values.yaml, templates/)
  manifests/               o chart renderizado, para instalar com kubectl apply
  exemplos/                Pods de demonstração (recusas do admission e leitura de backup)
scripts/
  build-and-push.sh        gera e publica as imagens amd64/arm64 no Docker Hub
  render-manifests.sh      regenera k8s/manifests a partir do chart
```

### Reconstruir as imagens (opcional)

Não é necessário para rodar o projeto. Só se o código mudar:

```bash
docker login
DOCKERHUB_USER=anapsdelfino VERSION=1.2.0 ./scripts/build-and-push.sh
```
