# POC DevOps na GCP

Do commit ao cluster: uma página estática publicada no GKE, com infraestrutura em Terraform, imagem verificada em pipeline e deploy por GitOps com Argo CD.

O app é simples de propósito. O foco é o caminho que ele percorre até produção.

## Arquitetura

```mermaid
flowchart LR
  dev[Commit na main] --> ci

  subgraph ci[GitHub Actions]
    direction LR
    t[1. Testar e escanear] --> p[2. Publicar na GCP] --> c[3. Atualizar o chart]
  end

  p -->|imagem| ar[Artifact Registry]
  c -->|nova tag| git[Chart no Git]
  git -->|lido pelo| argo[Argo CD]

  subgraph gke[GKE Autopilot]
    argo --> pods[Pods da página]
    lb[Load balancer] --> pods
  end

  ar -->|pull| pods
  user[Navegador] --> lb
```

O pipeline não tem acesso ao cluster. Ele publica a imagem e grava a tag no Git; quem aplica a mudança é o Argo CD, de dentro do GKE.

## Tecnologias

| Camada | Ferramenta |
|---|---|
| Infraestrutura como código | Terraform |
| Cluster | GKE Autopilot |
| Registro de imagens | Artifact Registry |
| Pipeline | GitHub Actions |
| Scan de vulnerabilidades | Trivy |
| Empacotamento | Helm |
| Entrega contínua | Argo CD |
| Validação local | kind |

## Estrutura

```text
.
├── index.html                     # página publicada
├── Dockerfile                     # nginx sem root
├── charts/gke-lab/                # chart Helm da aplicação
│   ├── values.yaml                # GKE (a tag é gravada pelo pipeline)
│   └── values-kind.yaml           # cluster local
├── terraform/                     # rede, GKE, registro e identidades
├── argocd/
│   ├── values.yaml                # instalação enxuta do Argo CD
│   └── application.yaml           # aplicação monitorada
└── .github/workflows/pipeline.yml
```

## Decisões

- **Sem chave de conta de serviço.** O GitHub Actions se autentica por Workload Identity Federation, e só a branch `main` deste repositório pode publicar.
- **Permissão mínima por etapa.** O job que publica na GCP não escreve no repositório, e o job que escreve no repositório não acessa a GCP.
- **A imagem publicada é a mesma que foi escaneada.** Ela passa de um job para o outro como artefato, sem novo build.
- **Tag imutável por versão.** Cada imagem usa o SHA do commit, nunca `latest`.
- **Actions fixadas por commit.** Uma tag pode ser trocada; um commit, não.
- **Container sem root**, sem escalonamento de privilégio e sem capabilities extras.
- **O Git é a fonte da verdade.** Com `prune` e `selfHeal`, o cluster volta sozinho ao que está no repositório.

## O que foi validado

| Teste | Resultado |
|---|---|
| Chart no cluster local (kind) | Pod pronto antes de ir para a nuvem |
| Imagem com vulnerabilidades | Barrada pelo pipeline, sem publicação |
| Mudança na página | No ar no GKE só com `git push` |
| Mudança de infraestrutura | Service trocado para load balancer pelo Git |
| Rollback | `git revert` do commit da tag trouxe a versão anterior |

## Como reproduzir

Pré-requisitos: Terraform, `gcloud`, `gke-gcloud-auth-plugin`, `kubectl`, Helm, Docker e um projeto GCP com faturamento ativo.

> O cluster, os Pods e o load balancer geram custo enquanto existirem.

**1. Infraestrutura**

Crie `terraform/terraform.tfvars`:

```hcl
project_id        = "SEU_PROJETO"
github_repository = "SEU_USUARIO/SEU_REPOSITORIO"
```

```bash
gcloud auth login --update-adc
gcloud config set project SEU_PROJETO
gcloud services enable serviceusage.googleapis.com cloudresourcemanager.googleapis.com
terraform -chdir=terraform init
terraform -chdir=terraform plan -out=tfplan
terraform -chdir=terraform apply tfplan
gcloud container clusters get-credentials gke-lab --region us-central1 --project SEU_PROJETO
```

**2. Pipeline**

Ajuste para o seu ambiente, usando os valores de `terraform -chdir=terraform output`:

- `IMAGE` e `workload_identity_provider` em `.github/workflows/pipeline.yml`
- `image.repository` em `charts/gke-lab/values.yaml`
- `repoURL` em `argocd/application.yaml`

O push na `main` testa, escaneia e publica a imagem.

**3. Argo CD**

```bash
helm upgrade --install argocd argo-cd \
  --repo https://argoproj.github.io/argo-helm --version 10.20.14 \
  --namespace argocd --create-namespace \
  -f argocd/values.yaml --wait --timeout 15m
kubectl apply -f argocd/application.yaml
kubectl get svc -n gke-lab
```

A página abre em `http://EXTERNAL-IP`.

**Rollback**

Reverta o commit `Atualiza a imagem para ...` da versão que quer desfazer:

```bash
git revert --no-edit COMMIT_DA_TAG
git push
```

**Limpeza**

A aplicação sai primeiro, porque o load balancer é criado pelo Kubernetes, e não pelo Terraform:

```bash
kubectl delete -f argocd/application.yaml
terraform -chdir=terraform destroy
```

## Limites e próximos passos

- Domínio próprio com HTTPS
- State do Terraform em um bucket, com `plan` em pull request
- Métricas, painéis e um SLO para a página
- Ambientes separados de teste e produção
- Backstage com um template que gera um serviço novo já neste padrão