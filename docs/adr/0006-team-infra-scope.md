# ADR-0006: 레포 범위를 팀 인프라로 넓힌다

## Status
Accepted (2026-11-30), 사용자 요청. ADR-0003 의 "본 레포의 책임 범위: 생성 + 수신 + 저장" 문장을 대체합니다. Producer 를 본 레포에서 관리한다는 ADR-0003 의 나머지 결정은 유지합니다.

## Context and Problem Statement

Team-Neki-Platform 은 GA4 일간 리포트를 S3 에 저장하는 파이프라인으로 시작했습니다 (ADR-0001, ADR-0003). 이후 레포가 실제로 관리하는 대상은 로그 적재 밖으로 넓어졌습니다.

- `infra/` 가 계정 IAM 을 관리 (yapp 의 Firehose 구성 정책, 전송 역할. #18)
- 다른 서비스가 쓰는 S3 버킷 5개를 가져와 설정과 lifecycle 을 관리 (Server 미디어, Workflow 수집, Sprint 첨부. #19, #25, #29)
- raw 토픽이 Server 의 앱 로그를 받음 (ADR-0004)
- Terraform 변경이 PR CI plan 과 승인 apply 를 거침 (ADR-0002, ADR-0005)
- Producer 가 GA4 외에 Amplitude(일·주·월간)와 Meta Ads(일간) 리포트를 Discord 로 보냄

하지만 AGENTS.md §1 과 README 는 여전히 이 레포를 "일간 집계 데이터를 생성·수신·저장하는 시스템"으로 설명하고, 범위가 넓어진 결정을 기록한 ADR 이 없습니다. AGENTS.md §2 에 따르면 ADR 이 최상위 권위라서, 문서만 고치면 ADR-0003 과 어긋납니다.

이 ADR 은 **레포가 무엇을 관리하고 무엇을 관리하지 않는지**를 정합니다.

## Goals
- 레포 범위를 실제 관리 대상에 맞춘다
- 다른 서비스 리소스를 이 레포로 가져올 때의 절차와 소유 경계를 정한다
- 앞으로 AWS 밖 대상이 들어와도 같은 운영(PR plan, 승인 apply)에 올릴 수 있게 한다

## Non-Goals
- 애플리케이션 배포 (서비스 이미지, 클러스터 매니페스트). 각 서비스·배포 레포 책임
- 다른 서비스 버킷 안의 객체와 경로 규칙. 그 객체를 쓰는 서비스 책임
- 분석/조회/시각화 (ADR-0001 유지)
- 기존 리소스 이름 변경 (rename 이 아니라 재생성, AGENTS.md §4)

## Decision Drivers
- 단일 운영자 부담 (레포·CI·자격증명이 늘수록 부담이 커짐)
- 변경 안전성 (모든 인프라 변경이 PR plan 과 승인 apply 를 거쳐야 함)
- 이미 굴러가는 상태와의 정합성 (state, workflow, secret 이 이 레포에 있음)

## Considered Options

| 후보 | 평가 |
|---|---|
| **이 레포를 팀 인프라 레포로 넓힘** | 지금 상태를 그대로 문서화. state·CI·승인 apply 를 다시 만들 필요 없음. 레포 이름(Platform)과도 맞음. 대신 로그 파이프라인과 팀 인프라가 한 레포에 섞임 ⭕ |
| 팀 인프라를 새 레포로 분리 | 레포 역할은 깔끔해지지만 state 이전, CI·승인 apply·secret 이중 운영이 필요. state 를 담은 `team-neki-log-production` 이 aggregation 데이터 버킷이기도 해서 분리 경계가 애매함 |
| 각 서비스 레포가 자기 인프라를 관리 | 버킷 설정이 레포마다 흩어지고, 계정 IAM 은 어느 레포에도 속하지 않음. 레포마다 AWS 관리자 키가 필요 |

## Decision

### 범위

Team-Neki-Platform 은 **팀 인프라를 코드로 관리하는 레포**입니다. 관리 대상은 세 갈래입니다.

| 갈래 | 위치 | 내용 |
|---|---|---|
| 팀 인프라 | `infra/` | 특정 데이터 토픽에 속하지 않는 팀 공용 리소스. 지금은 AWS 계정 IAM 과 다른 서비스가 쓰는 S3 버킷 설정. AWS 밖 대상(e.g. GitHub 조직 설정)도 이 범위에 들어올 수 있음 |
| 데이터 토픽 | `aggregation/`, `raw/` | 일간 집계 저장(ADR-0001), 앱 로그 적재(ADR-0004). 기존 결정 유지 |
| Producer | `scripts/`, `.github/workflows/` | 정기 리포트 생성. GA4 는 aggregation 에 저장하고 Discord 로 보냄. Amplitude, Meta Ads 는 Discord 로만 보냄 (ADR-0003 을 Discord 전용 리포트까지 넓힘) |

### 소유 경계

- 이 레포 : 리소스의 존재와 설정 (IAM 정책·역할, 버킷 암호화·Public Access Block·CORS·lifecycle)
- 각 서비스 : 버킷 안의 객체, 어떤 경로에 무엇을 쓰는지
- 다른 서비스 데이터에 닿는 변경(lifecycle 만료, 버킷 설정)은 PR 본문 Operational impact 에 영향받는 서비스와 데이터를 적음

### 기존 리소스 가져오기

- `import` 블록을 임시로 두고 `plan` 이 `0 to change` 인지 확인한 뒤 apply 하고, 끝나면 블록을 지움 (`infra/README.md`)
- 코드는 실물 설정과 한 글자도 달라서는 안 됨. 다르면 apply 가 운영 리소스 설정을 바꿈
- 가져온 뒤의 변경 PR 은 `plan` 에 그 PR 이 의도한 속성만 나와야 함. 다른 속성이 나오면 코드가 실물과 어긋난 것
- 가져온 리소스는 원래 이름을 유지함. `team-neki-log-<topic>-production-<role>` 네이밍은 이 레포가 새로 만드는 리소스에만 적용 (AGENTS.md §4)

### 새 대상 추가

- AWS 밖 provider 나 다른 계정은 기존 루트 모듈에 섞지 않고 루트 모듈을 따로 둠. state 를 나누는 이유는 `infra/main.tf` 와 같음 (한 루트의 실수가 다른 대상까지 번지지 않게)
- 루트 모듈을 더하면 `ci.yml` 의 matrix, main branch protection 의 required check, `terraform-apply.yml` 의 모듈 선택지에 함께 더함 (ADR-0002, ADR-0005)
- 새 자격증명이 필요하면 권한 범위와 보관 위치를 별도로 정함. IAM 확장은 기존대로 ADR 이 필요함 (AGENTS.md §8)

### Producer 분리 재검토 (ADR-0003 트리거)

ADR-0003 은 "Producer 가 다수가 될 때 (GA4 외 다른 source)" Producer 분리 ADR 을 새로 쓰라고 했고, Amplitude 리포트를 더한 시점(2026-09-12, #13)에 이 조건이 충족됐습니다. 검토 결과 **분리하지 않습니다**.

- 새 Producer 는 각자 독립된 cron 스크립트로 Discord 에 리포트를 보낼 뿐이고, 서로나 aggregation 과 공유하는 변환·라우팅이 없음
- 배포는 workflow 파일 머지로 끝나 aggregation Lambda 와 배포 주기가 충돌하지 않음
- 분리하면 CI 게이트와 secret 을 레포마다 따로 운영해야 함

따라서 ADR-0003 의 "다수 Producer" 트리거는 이 결정으로 소진합니다. 나머지 두 트리거(단순 호출/리포팅을 넘는 변환·라우팅, aggregation 과 다른 배포 주기)는 유지합니다.

### 바뀌지 않는 것
- 단일 운영자, state lock 없음 (AGENTS.md §5)
- AWS Budgets 월 $5 (계정 전체)
- 보안 금지사항 (AGENTS.md §6)

## Consequences

### Positive
- 문서와 실제 관리 대상이 일치함
- 팀 인프라 변경이 한 곳에서 PR CI plan 과 승인 apply 를 거침
- 계정 IAM 과 공용 버킷 설정의 출처가 하나임

### Negative / Risks
- 이 레포의 실수가 다른 서비스 데이터에 닿음. lifecycle 만료는 객체를 지우고, 설정 누락은 운영 버킷 설정을 바꿈 (실제로 `bucket_key_enabled` 를 빠뜨려 버킷 4개의 설정을 끌 뻔했음)
- 공개 레포라 팀 인프라 구성(버킷 이름, IAM 정책)이 공개됨. 비밀값은 여전히 secret 으로만 다룸
- repository secret 의 관리자 키 하나가 팀 리소스 전체에 닿음 (ADR-0005 에 적은 경계와 같음)
- 리소스 접두사 `team-neki-log-` 와 레포 역할이 어긋남. 이름을 바꾸면 재생성이라 유지함
- 계정 전체 Budgets 가 아직 `aggregation/infra` 에 있음. `infra` 로 옮기려면 state 이동이 필요해 별도 작업으로 둠

### Re-evaluation Triggers
- AWS 밖 대상을 처음 가져올 때 → 디렉토리 구조와 자격증명 보관 방식 재검토
- 두 사람 이상이 apply 할 때 → S3 state lock (`use_lockfile`) 도입
- 쓰기 권한자가 늘 때 → OIDC 역할 분리, secret 을 main 전용 Environment 로 이동

## References
- ADR-0001 (aggregation 저장), ADR-0003 (Producer 위치), ADR-0004 (raw), ADR-0005 (승인 apply)
- `infra/README.md` (가져온 버킷 목록과 import 절차)
- PR #18 (yapp IAM), #19 (버킷 5개 import), #25·#29 (lifecycle)
- Sprint BACKEND-301
