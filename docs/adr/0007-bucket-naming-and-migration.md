# ADR-0007: S3 버킷 이름 규칙 통일과 데이터 이관

## Status
Proposed (2026-12-23), 사용자 요청. Accepted 되면 ADR-0006 의 "`team-neki-log-<topic>-production-<role>` 네이밍은 이 레포가 새로 만드는 리소스에만 적용" 중 **S3 버킷**에 대한 부분을 대체합니다. 버킷이 아닌 리소스(IAM 역할, 전송 스트림, Lambda)의 이름 규칙은 그대로입니다.

이 ADR 은 규칙과 이관 계획까지만 정합니다. 버킷 생성, 서비스별 전환, 옛 버킷 삭제는 Accepted 뒤 단계마다 별도 PR 과 티켓으로 진행합니다.

## Context and Problem Statement

계정에는 S3 버킷 7개가 있습니다. 크기는 CloudWatch `BucketSizeBytes` 기준(2026-12-22)입니다.

| 버킷 | 담긴 데이터 | 크기 | 객체 수 |
|---|---|---|---|
| `yapp-neki-ap-northeast-2` | Server prod 미디어 (`logo/`, `photo-booth/`, `pose/`, `user-profiles/`), QR 파싱 실패 덤프 (`qr-dumps/`) | 3.6GB | 2,809 |
| `yapp-neki-staging-ap-northeast-2` | 같은 구성의 staging | 0.9GB | 733 |
| `prod-team-neki-workflow` | Workflow 수집 CSV 와 응답 원문 (`collect/`, 7일 만료) | 33MB | 833 |
| `staging-team-neki-workflow` | 같은 구성의 staging (3일 만료) | 2.4GB | 7,046 |
| `team-neki-sprint` | Sprint 위키 첨부 (`wiki-files/`, `wiki-images/`) | 5.7MB | 45 |
| `team-neki-log-production` | GA4 일간 집계 (`aggregation/`), 클라이언트 로그 (`raw/`), Terraform state (`terraform/state/`) | 1MB | 726 |
| `team-neki-log-staging` | 클라이언트 로그 staging (`raw/`) | 63KB | 77 |

문제는 세 가지입니다.

- **이름만 보고 알 수 있는 것이 없습니다.** 환경 표기가 `prod`, `staging`, 생략으로 제각각이고, 접두사도 `yapp-neki-`, `team-neki-`, `team-neki-log-` 로 다릅니다
- **성격이 다른 데이터가 한 버킷에 섞여 있습니다.** `qr-dumps/` 는 디버그 덤프인데 사용자 미디어 버킷에 있어서, 그 버킷에만 만료 규칙이 따로 붙어 있습니다. `team-neki-log-production` 에는 집계 결과, 앱 로그, Terraform state 가 같이 있습니다
- **새 버킷을 만들 기준이 없습니다.** AGENTS.md §4 의 `team-neki-log-<topic>-production-<role>` 는 데이터 토픽 기준이라 Server, Workflow, Sprint 같은 서비스 버킷에는 맞지 않습니다

## Goals
- 버킷 이름과 태그 규칙을 하나로 정하고, 규칙 위반을 리뷰가 아니라 `plan` 단계에서 막는다
- 성격이 다른 데이터를 버킷 단위로 나눈다
- 기존 데이터를 서비스 중단 없이 새 버킷으로 옮긴다

## Non-Goals
- `yapp` IAM 사용자의 `AmazonS3FullAccess` 축소. 서비스들이 이 권한으로 새 버킷에도 바로 접근하므로 이관 자체는 IAM 변경 없이 가능함. 범위 축소는 별도 ADR
- Terraform state backend 이전 (아래 "예외" 참조)
- `qr-dumps/` 를 log 버킷으로 분리하는 Server 코드 변경. 이관 때는 미디어와 함께 service 버킷으로 옮기고, 분리는 별도 작업
- 버킷이 아닌 리소스의 이름 변경

## Decision Drivers
- 단일 운영자 부담 (단계 수와 수동 작업)
- 서비스 무중단 (앱 사용자가 보는 이미지가 깨지지 않아야 함)
- 버킷 단위로만 걸 수 있는 설정 (CORS, versioning, 버킷 정책, 퍼블릭 노출)
- 계정 Budgets 월 $5

## Considered Options

### 이름 규칙

| 후보 | 평가 |
|---|---|
| **`<env>-<system>-<category>`** | 환경, 시스템, 데이터 성격이 이름에 모두 드러남. category 를 고정 목록으로 두어 `common` 같은 넓은 이름을 막을 수 있음. 기존 버킷과 표기가 달라 이관이 필요함 ⭕ |
| `<env>-<service>-<purpose>` | 서비스별로 버킷이 생겨 IAM 이 단순함. 하지만 purpose 가 자유 입력이라 `common` 같은 이름을 막지 못하고, 같은 성격의 설정이 서비스마다 복사됨 |
| `team-neki-log-<topic>-production-<role>` 확장 | 기존 규칙을 유지함. 하지만 서비스는 토픽이 아니고, staging 버킷마다 예외가 필요함 |

### 버킷을 나누는 축

| 후보 | 평가 |
|---|---|
| **시스템 × 데이터 성격, 서비스는 prefix** | 버킷 단위 설정이 달라지는 경계와 버킷 경계가 일치함. 서비스별 IAM 을 주려면 prefix 단위 정책이 필요함 ⭕ |
| 서비스마다 버킷 | IAM 은 버킷 단위로 단순함. 버킷 수가 서비스 × 환경으로 늘고, 같은 성격의 설정이 버킷마다 반복됨 |
| 시스템마다 버킷 하나 | 버킷 수는 최소. 사용자 미디어와 로그가 같은 CORS, 같은 정책을 공유하게 됨 |

### 무중단 전환 방식 (Server, Sprint)

| 후보 | 평가 |
|---|---|
| **dual read + dual delete** | 읽기는 새 버킷부터 보고 없으면 옛 버킷, 삭제는 두 버킷 모두. 저장소 접근이 adapter 한 곳에 모여 있어 변경이 작음 ⭕ |
| dual write | Server 업로드는 클라이언트(iOS, Admin)가 presigned PUT URL 로 S3 에 직접 올림. URL 하나는 버킷 하나만 가리키므로 서버가 두 번 쓸 수 없고, 앱까지 바꿔야 함 |
| S3 Replication (옛 버킷 -> 새 버킷) | 코드 변경이 없음. 하지만 양쪽에 versioning 이 필요하고 한 번 켜면 끌 수 없음 (suspend 만 가능). 운영 중인 옛 버킷 설정을 영구히 바꾸고, 삭제 동기화도 따로 설정해야 함 |

## Decision

### 이름

- 형식 : `<env>-<system>-<category>`
- env : `prd`, `stg`, `dev`
- system : 사용자와 도메인이 따로 있는 시스템. 지금은 `neki`(앱과 그 백엔드 전체), `sprint`(팀 내부 도구)
- category : `pipeline`, `service`, `log`, `admin` 중 하나
- 같은 시스템 안의 서비스는 버킷 안에서 prefix 로 나눔
- 검사 패턴 : `^(prd|stg|dev)-[a-z0-9]+-(pipeline|service|log|admin)$`

시스템 단위로 나누는 이유는 읽는 쪽과 CORS 출처가 다르기 때문입니다. Sprint 첨부를 `prd-neki-service` 에 넣으면 앱 출처와 Sprint 출처를 한 버킷의 CORS 에 같이 열게 됩니다.

### category 정의

이름은 좁게 두고 범위는 정의로 정합니다. 새 데이터가 정의에 맞으면 prefix 로 넣고, 맞지 않으면 새 category 를 이 ADR 의 후속 ADR 로 더합니다. 넓은 이름은 무엇을 넣으면 안 되는지 알려주지 못합니다. 그래서 `qr-dumps/` 처럼 엉뚱한 데이터가 쌓입니다.

| category | 정의 | 쓰는 쪽 | 읽는 쪽 | 버킷 단위 설정 |
|---|---|---|---|---|
| `pipeline` | 배치가 만들고 배치나 분석이 읽는 데이터. 다시 만들 수 있음 | Workflow, Producer, aggregation Lambda | 배치, 분석 | CORS 없음, versioning 없음 |
| `service` | 앱 사용자가 만들거나 앱 사용자에게 보이는 데이터. 다시 만들 수 없음 | Server (클라이언트 presigned PUT 포함) | 앱 사용자 (Server 경유) | 클라이언트 출처 CORS |
| `log` | 쓴 뒤 고치지 않는 기록. 오래 보관하고 분석용으로 읽음. e.g. 클라이언트 로그, 디버그 덤프 | Firehose 등 수집기 | 분석 | CORS 없음 |
| `admin` | 어드민만 읽는 데이터. e.g. 일괄 업로드 원본 파일, 내보내기 결과 | 어드민 | 어드민만 | 어드민 출처 CORS |

- 어드민이 올렸더라도 앱 사용자에게 보이는 데이터(e.g. 일괄 업로드한 포즈 이미지)는 `service` 임. 누가 올렸는지가 아니라 누가 읽는지로 나눔
- 보관 기간은 버킷을 나누는 기준이 아님. lifecycle 규칙은 prefix 로 걸 수 있음 (e.g. `pipeline` 안에서 `collect/` 는 7일, `aggregation/` 은 만료 없음)
- Server stdout 로그는 Loki 로 가므로 `log` 버킷 대상이 아님

### 태그

모든 새 버킷에 아래 4개를 답니다. 태그는 Terraform 이 이름에서 뽑아 만들므로 빠지거나 이름과 어긋날 수 없습니다.

- Project : `team-neki`
- Environment : 이름의 env
- System : 이름의 system
- ManagedBy : `Team-Neki-Platform`

### 강제 방식

- 새 버킷은 `infra/s3.tf` 의 목록에 이름만 적음
- `aws_s3_bucket` 의 `lifecycle.precondition` 이 이름을 패턴으로 검사함. 어긋나면 `plan` 이 실패하고, PR CI 의 `terraform (infra)` check 가 머지를 막음 (ADR-0002)
- 공통 설정 : SSE-S3, Public Access Block 4개 전부 차단, 버킷 정책 없음
- 가져온 기존 버킷은 이관이 끝나 관리에서 빠질 때까지 검사 대상이 아님

### 새 버킷과 이관 대상

| 새 버킷 | 옮겨 올 데이터 | 버킷 단위 설정 |
|---|---|---|
| `prd-neki-service` | `yapp-neki-ap-northeast-2` 전체 (`qr-dumps/` 포함) | 지금 미디어 버킷과 같은 CORS, `qr-dumps/` 365일 만료 |
| `stg-neki-service` | `yapp-neki-staging-ap-northeast-2` 전체 | 같음 |
| `prd-neki-pipeline` | `prod-team-neki-workflow` 의 `collect/`, `team-neki-log-production` 의 `aggregation/` | `collect/` 7일 만료 |
| `stg-neki-pipeline` | `staging-team-neki-workflow` 의 `collect/` | `collect/` 3일 만료 |
| `prd-neki-log` | `team-neki-log-production` 의 `raw/` | 없음 |
| `stg-neki-log` | `team-neki-log-staging` 의 `raw/` | 없음 |
| `prd-sprint-service` | `team-neki-sprint` 전체 | 없음 (Sprint 는 서버를 거쳐 올리고 내려받음) |

`admin` 버킷은 지금 담을 데이터가 없어 만들지 않습니다. 필요해질 때 같은 규칙으로 만듭니다.

### 이관 원칙

- **키는 바꾸지 않고 버킷만 바꿈.** Server 와 Sprint 의 DB 는 버킷 이름 없이 키만 저장하므로 (Server `TB_MEDIA.storage_key`, `TB_SHARE_LINK.storage_key`, Sprint `WikiImage.s3Key`, `WikiFile.s3Key`), 키가 같으면 DB 를 다시 쓰지 않아도 됨. 같은 이유로 `raw/client-log/`, `aggregation/`, `collect/` prefix 도 그대로 둠
- 한 단계는 한 서비스. 단계마다 PR 과 티켓을 따로 둠
- 옛 버킷은 지우기 전까지 그대로 읽히게 둠

### 이관 절차: Server, Sprint

두 서비스는 앱 사용자나 팀원이 실시간으로 읽으므로 두 버킷이 동시에 유효한 기간을 둡니다. Server 는 버킷 이름을 `application-s3.yaml` 의 프로필별 값으로, Sprint 는 ConfigMap `sprint-config` 의 `S3_BUCKET` 으로 정합니다. S3 접근은 각각 `S3MediaStorageAdapter`, `src/lib/s3.ts` 에 모여 있습니다.

```text
1. 새 버킷 생성 (CORS 포함)                                   Platform
2. 배포: 읽기(Get, Head) = 새 버킷 먼저, 없으면 옛 버킷            서비스
         삭제 = 두 버킷 모두
         쓰기(presign, Put) = 아직 옛 버킷
         옛 버킷에서 읽힌 횟수를 메트릭으로 남김
3. 설정 변경: 쓰기를 새 버킷으로                                 서비스
4. presign 만료(Server 10분)를 기다린 뒤 옛 버킷 -> 새 버킷 복사     운영
5. 정합성 확인                                                운영
   - DB 의 키 전부가 새 버킷에 있는지 대조
   - DB 에 없는 키가 새 버킷에 있으면 삭제
   - 옛 버킷 읽기 메트릭이 일정 기간 0 인지 확인
6. 배포: 읽기와 삭제를 새 버킷만 하도록 되돌림                     서비스
7. 옛 버킷 보관 후 삭제 (아래 "옛 버킷 정리")                      Platform
```

- 2 와 3 을 나누는 이유 : rolling 배포 중에는 옛 pod 와 새 pod 가 함께 돌아감. 쓰기까지 한 번에 바꾸면 새 pod 가 새 버킷에 올린 객체를 옛 pod 가 찾지 못해 404 가 남
- 복사를 3 뒤에 하는 이유 : 쓰기 전환과 presign 만료 뒤에는 옛 버킷에 새 객체가 들어오지 않으므로 복사가 한 번이면 됨. 먼저 복사하면 그 뒤에 올라온 객체와, 옛 버킷에서만 지워진 객체가 어긋남
- dual delete 가 필요한 이유 : 새 버킷에서만 지우면 4 의 복사가 옛 버킷에 남은 객체를 되살림
- 4 의 복사 중에 같은 객체가 삭제되면 드물게 복사가 늦게 끝나 객체가 되살아날 수 있음. 5 의 대조에서 DB 에 없는 키로 드러남
- Redis 캐시 키(`media:binary:{objectKey}`)에는 버킷 이름이 없어 이관 영향이 없음
- Server 의 기본 프로필 이미지 `user-profiles/default_profile.png` 는 코드가 키를 직접 가리키므로 반드시 복사되어야 함
- Sprint 는 객체가 45개인 내부 도구라, 잠깐 멈추는 것이 허용되면 2, 6 없이 "복사, ConfigMap 전환, 재복사" 로 줄일 수 있음

### 이관 절차: Workflow

두 버킷을 같이 쓰는 기간이 필요 없습니다. Secret `prefect-workflow` 의 `S3_BUCKET` 만 새 버킷으로 바꿉니다.

- manifest 테이블(`tb_store_collect_manifest.s3_path`)이 `s3://<bucket>/collect/...` 전체 경로를 저장하고, 읽을 때 그 경로의 버킷을 씀. 전환 전 manifest 는 옛 버킷을 계속 가리키고 그대로 읽힘
- `collect/` 는 lifecycle 로 3일(staging), 7일(prod) 뒤 사라지므로 복사하지 않음. 옛 버킷은 만료 기간이 지나 비면 정리함
- Secret 은 git 밖에서 직접 관리하므로 변경 내역을 티켓에 남김

### 이관 절차: 클라이언트 로그 (Firehose)

실시간으로 읽는 곳이 없어 두 버킷을 같이 쓰는 기간이 필요 없습니다.

1. 전송 역할 정책에 새 버킷의 `raw/` 를 더함 (`infra/`)
2. 전송 스트림 대상을 새 버킷으로 바꿈 (`raw/infra/firehose.tf`)
3. 버퍼 간격(900초)이 지난 뒤 옛 버킷 `raw/` 를 새 버킷으로 복사
4. 전송 역할 정책에서 옛 버킷을 뺌

1 ~ 4 동안 전송 역할이 두 버킷의 `raw/` 에 쓸 수 있습니다. prefix 범위는 그대로이고 기간이 정해진 확장이라 이 ADR 로 근거를 둡니다 (AGENTS.md §8).

### 이관 절차: aggregation

하루 1번 쓰므로 실행과 실행 사이에 전환합니다. Lambda 의 `S3_BUCKET` 과 IAM 정책의 대상 ARN 을 새 버킷으로 바꾸고, 옛 `aggregation/` 을 복사합니다. 쓰기 범위는 `aggregation/` prefix 와 `s3:PutObject` 그대로입니다 (AGENTS.md §6). `prd-neki-pipeline` 에도 versioning 을 걸지 않으므로 ADR-0001 의 멱등성 트레이드오프는 유지됩니다.

IAM 으로 `aggregation/` 을 읽는 외부 소비자가 있다면 전환 전에 새 경로를 알려야 합니다.

### 옛 버킷 정리

- 이관이 끝난 옛 버킷은 30일 보관함
- Terraform 에서는 `removed { lifecycle { destroy = false } }` 로 관리만 해제함. 리소스를 코드에서 지우면 destroy 가 되므로 쓰지 않음
- 보관 기간이 지나면 승인을 받아 콘솔에서 비우고 삭제함. `terraform destroy` 는 쓰지 않음 (AGENTS.md §6)

### 예외: `team-neki-log-production`

aggregation 과 raw 를 옮기면 이 버킷에는 Terraform state 만 남습니다. 이 버킷은 지우지 않고 state 전용으로 둡니다. 이름은 규칙에 맞지 않지만 바꿀 수 없고, state 를 다른 버킷으로 옮기는 일은 루트 모듈 3개의 backend 를 바꾸는 별도 작업이라 이 ADR 범위 밖입니다. 데이터와 state 를 분리한다는 목적은 이관만으로 달성됩니다.

### 미결정 사항 (Accepted 전에 정함)

- Server staging 미디어(0.9GB)를 복사할지, 새 버킷에서 빈 상태로 시작할지. 빈 상태로 시작해도 `user-profiles/default_profile.png` 같은 고정 키 객체는 옮겨야 함
- aggregation 이관을 이번 범위에 넣을지. 넣지 않으면 `team-neki-log-production` 에 집계 데이터와 state 가 계속 함께 있음
- Sprint 를 무중단 절차로 할지, 짧은 중단을 허용할지

### 진행 순서

위험이 작은 것부터 진행합니다. 각 단계는 앞 단계가 끝난 뒤 시작합니다.

1. 새 버킷 7개 생성과 이름 검사 (Platform)
2. Workflow (복사 없음)
3. 클라이언트 로그 (Firehose)
4. aggregation (미결정 사항에 따라)
5. Sprint
6. Server staging, 이어서 prod
7. 옛 버킷 정리

## Consequences

### Positive
- 이름만 보고 환경, 시스템, 데이터 성격을 알 수 있음
- 이름과 태그 규칙이 `plan` 에서 강제되어 리뷰에서 놓칠 수 없음
- 사용자 미디어, 로그, 배치 데이터가 버킷 단위로 분리되어 CORS 와 정책을 따로 걸 수 있음
- 데이터와 Terraform state 가 분리됨

### Negative / Risks
- Server 와 Sprint 에 이관 전용 코드(dual read, dual delete)를 넣었다가 빼야 함. 두 번의 배포가 더 필요함
- 이관 기간 동안 데이터가 두 벌로 있음. 약 4.5GB, 월 $0.1 남짓으로 Budgets 안임
- 버킷 이름 규칙이 두 개(버킷, 버킷이 아닌 토픽 리소스)로 나뉨
- 서비스별 IAM 을 좁힐 때 버킷이 아니라 prefix 단위로 정책을 써야 함
- `team-neki-log-production` 은 규칙의 영구 예외로 남음
- S3 버킷 이름은 전역에서 유일해야 함. 짧은 이름이라 생성 전에 다른 계정이 먼저 가져갈 수 있고, 그러면 생성이 실패함 (2026-12-23 `head-bucket` 기준 7개 모두 404 로 비어 있음)

### Re-evaluation Triggers
- 정의에 맞지 않는 데이터가 생길 때 → category 추가 ADR
- 다른 AWS 계정이나 리전에 버킷을 만들 때 → 이름에 계정, 리전 구분이 필요한지 재검토
- 서비스별 자격증명을 분리할 때 → prefix 단위 IAM 정책 설계

## References
- ADR-0001 (aggregation 저장), ADR-0002 (CI 게이트), ADR-0004 (raw), ADR-0006 (팀 인프라 범위)
- `infra/README.md` (가져온 버킷과 lifecycle)
- Team-Neki-Server `modules/aws/src/main/resources/application-s3.yaml`, `S3MediaStorageAdapter.kt`
- Team-Neki-Workflow `src/neki_workflow/flows/stores/common/storage.py`, `manifest.py`
- Team-Neki-Sprint `src/lib/s3.ts`
- Sprint BACKEND-330 (에픽 BACKEND-124)
