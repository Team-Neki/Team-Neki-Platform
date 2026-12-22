# Team-Neki-Platform

Team-Neki-Platform 은 팀 인프라를 코드로 관리하는 레포입니다 ([ADR-0006](docs/adr/0006-team-infra-scope.md)). 관리 대상은 세 갈래입니다.

| 갈래 | 위치 | 내용 | 문서 |
|---|---|---|---|
| 팀 인프라 | `infra/` | AWS 계정 IAM, 다른 서비스가 쓰는 S3 버킷 5개(Server 미디어, Workflow 수집, Sprint 첨부)의 설정과 lifecycle | [infra/README.md](infra/README.md) |
| aggregation | `aggregation/` | GA4 일간 리포트를 API Gateway, Lambda 를 거쳐 S3 에 저장 | [HLD](docs/hld/aggregation.md), [LLD](docs/lld/aggregation.md) |
| raw | `raw/` | 앱 클라이언트 로그를 Firehose 로 S3 에 적재 | [HLD](docs/hld/raw.md), [raw/README.md](raw/README.md) |
| Producer | `scripts/`, `.github/workflows/` | GA4, Amplitude, Meta Ads 정기 리포트 | [ADR-0003](docs/adr/0003-producer-in-repo.md) |

애플리케이션 배포와 분석/조회/시각화는 이 레포 범위가 아닙니다. 다른 서비스의 리소스는 존재와 설정만 이 레포가 소유하고, 안에 쌓이는 객체는 그 서비스 소관입니다.

스택: Python 3.13 · Terraform · AWS (IAM, S3, API Gateway HTTP API, Lambda arm64, Kinesis Data Firehose, CloudWatch Logs, Budgets) · 단일 계정 / 단일 리전(ap-northeast-2)

## 데이터 흐름

```mermaid
flowchart LR
    subgraph Producer["Producer (GitHub Actions cron, 10:00 KST)"]
        GA["GA4 일간"]
        AMP["Amplitude 일·주·월간"]
        META["Meta Ads 일간"]
    end
    Discord["Discord"]

    App["iOS / Android"]
    Server["Team-Neki-Server<br/>POST /api/logs"]

    subgraph AWS["AWS (ap-northeast-2)"]
        APIGW["API Gateway"]
        Lambda["Lambda<br/>검증, 정규화"]
        FH["Firehose<br/>환경별 스트림"]
        S3[("S3<br/>team-neki-log-#lt;env#gt;")]
    end

    GA -->|HTTPS POST| APIGW
    APIGW --> Lambda
    Lambda -->|"PutObject aggregation/"| S3
    GA --> Discord
    AMP --> Discord
    META --> Discord
    App -->|HTTPS, JWT| Server
    Server -->|PutRecordBatch| FH
    FH -->|"PutObject raw/client-log/"| S3
```

- aggregation 키 : `aggregation/year=YYYY/month=MM/day=DD/ga4-daily-report.json`
- raw 키 : `raw/client-log/year=YYYY/month=MM/day=DD/*.gz` (KST 도착 날짜, GZIP, 버퍼 5MiB / 900초)
- 버킷은 환경별로 `team-neki-log-production`, `team-neki-log-staging` 두 개. aggregation 은 production 에만 씀
- Server 는 실행 환경의 스트림 하나에만 쓰고, Firehose 는 환경별 전송 역할로 자기 환경 버킷의 `raw/` 에만 씀 ([HLD raw](docs/hld/raw.md) 그림 참고)

## Terraform 루트 모듈

루트 모듈은 세 개이고, state 는 모두 `team-neki-log-production` 버킷의 `terraform/state/<루트>.tfstate` 에 있습니다. lock 이 없으므로 동시에 apply 하지 않아야 합니다.

```mermaid
flowchart LR
    AGG["aggregation/infra<br/>버킷 team-neki-log-production<br/>Lambda, API Gateway, Budgets"]
    INFRA["infra<br/>계정 IAM<br/>(전송 역할, yapp 정책)<br/>가져온 버킷 5개"]
    RAW["raw/infra<br/>Firehose 스트림, staging 버킷"]

    AGG -->|state 버킷| INFRA
    AGG -->|state 버킷, 운영 적재 버킷| RAW
    INFRA -->|전송 역할| RAW
```

화살표는 앞 모듈이 만든 것을 뒤 모듈이 쓴다는 뜻이고, 처음 적용할 때의 순서이기도 합니다. 예를 들어 `raw/infra` 는 전송 역할 ARN 을 이름으로 조합하므로 역할이 없으면 스트림 생성이 실패합니다.

## 배포

Terraform 변경은 PR plan 과 승인 apply 를 거칩니다 ([ADR-0002](docs/adr/0002-lint-and-ci-pipeline.md), [ADR-0005](docs/adr/0005-approved-terraform-apply.md)).

```mermaid
sequenceDiagram
    actor Op as 운영자 (koosco)
    participant PR as Pull Request
    participant CI as ci.yml
    participant WF as Terraform approved apply
    participant AWS as AWS / state

    Op->>PR: PR 생성
    PR->>CI: 모듈별 fmt, validate, plan (-lock=false)
    CI-->>PR: terraform check 3개 통과해야 머지 가능
    Op->>PR: squash merge
    Op->>WF: Run workflow (main, 모듈 선택)
    WF->>AWS: plan -out=tfplan
    WF-->>Op: Summary (리소스 주소, 작업, 바뀌는 속성 이름)
    Note over WF: 변경 없음이면 종료<br/>삭제·교체 plan 은 차단 (null_resource 제외)
    Op->>WF: Review deployments 에서 승인
    WF->>WF: 승인 설정과 main SHA 재확인
    WF->>AWS: 저장된 plan 만 apply
```

- plan 에는 이 commit 의 diff 만이 아니라 마지막 apply 이후 main 에 쌓인 미적용 변경과 drift 되돌리기가 함께 들어 있음. Summary 는 값을 숨기고 속성 이름만 보여 줌
- 승인 대기 중인 실행도 concurrency 그룹을 잡고 있어 새 실행은 대기함. 만료되었거나 승인하지 않을 실행은 Reject 한 뒤 새로 실행
- apply 가 진행 중인 실행은 취소하지 말고 완료를 확인. 로컬 apply 와 동시에 실행하지 않음
- main 이 바뀌었거나 plan artifact(암호화, 1일 보관)가 만료되면 새로 실행
- `aggregation/infra` 는 apply 전에 Lambda zip 을 빌드함 (`aggregation/infra/build.sh`, [LLD §9.1](docs/lld/aggregation.md#91-lambda-코드-패키징-전략))
- 설정 : Environment `terraform-apply` (required reviewer `koosco`, main 만 허용, 관리자 우회 금지), secret `AWS_ACCESS_KEY_ID`·`AWS_SECRET_ACCESS_KEY`·`TF_VAR_ALERT_EMAIL`·`TF_PLAN_KEY`. Environment 를 지우면 승인 게이트도 사라짐. `TF_PLAN_KEY` 를 회전하면 기존 실행 대신 새로 실행
- PR CI 의 plan 도 AWS 키와 `TF_VAR_ALERT_EMAIL` 을 씀. 회전 중에 비우면 required check 가 실패해 문서 전용 PR 까지 머지가 막힘

로컬 apply 도 사람이 plan 을 보고 승인한 뒤라면 할 수 있습니다 (AGENTS.md §7). `infra` 는 자기 권한을 다루므로 관리자 자격증명이 필요하고, `aggregation/infra` 는 `terraform.tfvars`(`alert_email`)와 빌드 도구(`bash`, `python3` + `pip`, `zip`)가 필요합니다.

```sh
cd <루트 모듈>
terraform init
terraform plan
terraform apply
```

## 개발

```sh
# 의존성 (CI 와 같음)
python3 -m pip install ruff -r aggregation/src/requirements.txt -r aggregation/tests/requirements.txt

# 테스트 (aggregation/tests, scripts/tests)
pytest

# 린트·포맷
ruff check .
ruff format --check .

# Terraform (루트 모듈마다)
terraform fmt -check -recursive
terraform -chdir=infra init -backend=false && terraform -chdir=infra validate
```

## 레포 구조

```text
.
├── infra/            # 팀 인프라: 계정 IAM, 가져온 버킷 설정 (ADR-0006)
├── aggregation/      # 일간 집계 토픽
│   ├── src/          # Lambda handler, JSON Schema
│   ├── tests/        # pytest
│   └── infra/        # Terraform, Lambda 빌드 스크립트
├── raw/              # 원본 로그 토픽 (실행 코드 없음)
│   └── infra/        # Terraform (Firehose 전송 스트림, staging 버킷)
├── scripts/          # Producer 스크립트와 테스트
├── docs/
│   ├── adr/          # 의사결정 기록 (최상위 권위)
│   ├── hld/          # 토픽별 HLD
│   ├── lld/          # 토픽별 LLD
│   └── spec/         # 작업 규약 (commit 컨벤션)
├── .github/          # CI, 승인 apply, Producer workflow, PR 템플릿
├── .claude/          # 에이전트 hook
├── AGENTS.md         # 작업 규칙 (CLAUDE.md 는 심볼릭 링크)
└── pyproject.toml    # ruff·pytest 설정
```

## 문서 인덱스

의사결정 권위 순서: **ADR > HLD > LLD > 코드 > 컨벤션** ([AGENTS.md §2](AGENTS.md))

### ADR
- [ADR-0001: Aggregation Storage on S3](docs/adr/0001-aggregation-storage-on-s3.md)
- [ADR-0002: Lint·Test CI 게이트와 에이전트 자동 정리 hook](docs/adr/0002-lint-and-ci-pipeline.md)
- [ADR-0003: Producer 책임을 본 레포 범위에 포함](docs/adr/0003-producer-in-repo.md)
- [ADR-0004: Raw Client Log Ingestion via Firehose](docs/adr/0004-raw-client-log-firehose.md)
- [ADR-0005: 수동 실행과 사용자 승인에 따른 Terraform 적용](docs/adr/0005-approved-terraform-apply.md)
- [ADR-0006: 레포 범위를 팀 인프라로 넓힌다](docs/adr/0006-team-infra-scope.md)
- [ADR-0007: S3 버킷 이름 규칙 통일과 데이터 이관](docs/adr/0007-bucket-naming-and-migration.md) (Proposed)

### 설계·운영
- [infra/README.md](infra/README.md): 가져온 버킷 목록, lifecycle, IAM 범위, import 절차
- [HLD: Aggregation](docs/hld/aggregation.md), [LLD: Aggregation](docs/lld/aggregation.md), [aggregation/README.md](aggregation/README.md)
- [HLD: Raw](docs/hld/raw.md), [raw/README.md](raw/README.md)

### 컨벤션
- [AGENTS.md](AGENTS.md): 사람·AI 공통 작업 규칙
- [Commit 컨벤션](docs/spec/commit-convention.md)
- [PR 템플릿](.github/PULL_REQUEST_TEMPLATE.md)

진행 중인 작업은 Sprint 에픽 BACKEND-124(AWS 리소스 관리)에서 관리합니다.

## 기여 규칙 (핵심만)

전체 규칙은 [AGENTS.md](AGENTS.md)에 있습니다. 자주 어기는 항목은 다음과 같습니다.

- 토픽 경계를 넘지 않음. aggregation 작업 중 raw 코드를 미리 만들지 않음
- ADR 과 다른 코드는 버그. 임의 변경으로 ADR 을 우회하지 말고 먼저 ADR 을 갱신
- IAM 권한, S3 prefix, Public Access Block 을 임의로 넓히지 않음
- 가져온 리소스의 설정은 실물과 같아야 함. import 직후 `plan` 은 `0 to change`, 이후 변경 PR 의 `plan` 에는 의도한 속성만 나와야 함
- Commit/PR 제목은 `type(scope): 한국어 제목` + `Refs: ADR-XXXX` trailer. scope 는 `infra`, `aggregation`, `raw`, `producer`, `docs`, `ci`, `repo`
- CI 가 머지 게이트. `terraform (<모듈>)` check 3개가 required

## 비용·운영 가정

- aggregation : 일 1회 호출, 페이로드 < 1 MB, 예상 월 비용 < $1
- raw : 앱 사용량에 비례 (Firehose 수집 + S3 PUT). 월 Firehose 비용 $1 초과가 재검토 트리거
- AWS Budgets 월 $5 (계정 전체, 실제 80% 또는 예측 100% 초과 시 알림). 리소스는 `aggregation/infra/budgets.tf`
- 가정에 어긋나는 패턴이 보이면 [ADR-0001](docs/adr/0001-aggregation-storage-on-s3.md#consequences), [ADR-0004](docs/adr/0004-raw-client-log-firehose.md#re-evaluation-triggers) 의 Re-evaluation Triggers 부터 확인
