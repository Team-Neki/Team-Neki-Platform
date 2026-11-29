# infra

토픽에 속하지 않는 계정 단위 리소스를 관리한다. 현재는 IAM 뿐이다.

`aggregation/infra` 와 state 를 나눠 쓴다. 같은 버킷의 다른 키(`terraform/state/infra.tfstate`)다.
계정 권한이 토픽 state 에 섞이면 토픽 하나를 destroy 할 때 권한까지 같이 날아간다.

## 무엇을 만드는가

| 리소스 | 역할 |
|---|---|
| `team-neki-log-raw-production-firehose-delivery` | Firehose 가 맡아 운영 버킷에 쓰는 전송 역할 |
| `team-neki-log-raw-staging-firehose-delivery` | 같은 역할의 staging 버킷용 (ADR-0004) |
| `team-neki-log-infra-production-yapp-firehose` | yapp 이 전송 스트림을 구성할 수 있게 하는 정책 |

전송 스트림 자체는 만들지 않는다. 여기서 주는 것은 **구성할 수 있는 권한**까지다.
스트림은 토픽 모듈이 만든다 (`raw/infra`, ADR-0004).

### S3 버킷

계정의 버킷 5개를 가져와 관리한다. 전부 콘솔이나 다른 레포에서 만들어진 것이고
신규 생성이 아니다.

| 버킷 | 쓰는 곳 |
|---|---|
| `yapp-neki-ap-northeast-2` | Server prod 미디어 |
| `yapp-neki-staging-ap-northeast-2` | Server staging 미디어 |
| `staging-team-neki-workflow` | Workflow 수집 적재 (staging) |
| `prod-team-neki-workflow` | Workflow 수집 적재 (prod) |
| `team-neki-sprint` | Sprint 앱 첨부 |

**설정은 실물과 한 글자도 달라서는 안 된다.** 다르면 apply 가 운영 버킷의 설정을
바꾼다. `plan` 이 `0 to change` 가 아니면 코드가 틀린 것이지 실물이 틀린 것이
아니다. 실제로 `bucket_key_enabled` 를 빠뜨렸다가 버킷 4개의 설정을 끌 뻔했다.

버저닝은 일부러 선언하지 않는다. 실물이 미설정 상태라 `Disabled` 로 선언하면
apply 가 설정을 새로 거는 변경이 된다. 없는 것을 없다고 쓰는 방법이 Terraform 에
없다.

lifecycle 은 다음 경로에 적용한다. 보관 기간은 객체 생성일 기준이며, 기존 객체에도
적용한다. Workflow `collect/` 아래의 CSV 와 `_raw/` 응답 원문을 모두 포함한다.

| 버킷 | 경로 | 만료 기간 |
|---|---|---|
| `yapp-neki-ap-northeast-2` | `qr-dumps/` | 365일 |
| `yapp-neki-staging-ap-northeast-2` | `qr-dumps/` | 365일 |
| `staging-team-neki-workflow` | `collect/` | 3일 |
| `prod-team-neki-workflow` | `collect/` | 7일 |

`qr-dumps/` 는 Server 의 QR 파싱 실패 HTML 덤프다(BACKEND-167).
각 lifecycle 리소스가 버킷의 lifecycle 설정 전체를 소유하므로, 규칙은 콘솔이 아니라
`s3.tf` 에 rule 블록으로 더한다. 콘솔에서 더한 규칙은 다음 apply 가 지운다.
Workflow 소비자의 manifest 조회는 7일 이내 사이클을 대체 후보로 사용하므로,
staging 에서는 manifest 가 가리키는 객체가 먼저 만료될 수 있다.

`aggregation/infra` 가 관리하는 `team-neki-log-production` 은 여기 없다. 그쪽
state 소관이다.

버킷을 더 가져올 때는 `import` 블록을 임시로 두고 `plan` 이 `0 to change` 인지
본 뒤 apply 하고, 끝나면 블록을 지운다. 블록을 남겨두면 이미 끝난 일이 아직
남은 일처럼 보인다.

## 왜 역할을 여기서 만드는가

전송 스트림을 만들려면 역할을 Firehose 에 넘겨야 한다(`iam:PassRole`). 역할 생성까지
yapp 에 열어주면 임의의 권한을 가진 역할을 만들어 자신에게 넘길 수 있다. 권한 상승
통로가 열리는 것이다. 그래서 역할은 관리자가 코드로 만들고, yapp 에게는 **이 역할만,
Firehose 에게만** 넘길 수 있는 권한을 준다.

## 적용

**yapp 자격증명으로는 적용할 수 없다.** 자기에게 권한을 주는 일이라 관리자 자격증명이
필요하다. 최초 1회는 admin 으로 적용한다.

```bash
cd infra
terraform init
terraform plan
terraform apply
```

적용 뒤 `firehose_delivery_role_arns` 의 환경별 역할을 전송 스트림 정의에 넘긴다. `raw/infra` 는
역할 이름으로 ARN 을 조합하므로, 이 모듈을 `raw/infra` 보다 먼저 적용해야 한다.

## 범위를 좁힌 지점

- 전송 역할은 자기 환경 버킷의 `raw/` 밖으로 쓰지 못한다 (운영 `team-neki-log-production`,
  staging `team-neki-log-staging`). `aggregation/` 은 Lambda 영역이라 전송 역할이 닿으면 안 되고,
  staging 역할은 운영 버킷에 닿지 않는다
- yapp 은 이름이 `team-neki-log-` 로 시작하는 전송 스트림만 다룬다
- `iam:PassRole` 은 전송 역할 둘로 못박고 `iam:PassedToService` 조건까지 걸었다

prefix 를 `raw/` 로 잡은 것은 AGENTS.md §4 의 토픽 표에서 원본 로그 수집이 `raw` 이기
때문이다. 다른 토픽에 붙일 거라면 `firehose_s3_prefix` 와 `delivery_role_name` 을 함께
바꾼다.

## 알려진 한계

콘솔에서 전송 스트림을 만들 때 역할 선택 드롭다운은 `iam:ListRoles` 를 요구한다. 이
정책에는 없다. 콘솔로 끝까지 만들려면 ARN 을 직접 입력하거나 `iam:ListRoles` 를 더해야
한다. Terraform 으로 만들면 필요 없다.

## 승인 후 GitHub Actions 적용

[ADR-0005](../docs/adr/0005-approved-terraform-apply.md)에 따라 Actions의
`Terraform approved apply` → Run workflow → main → 모듈 `infra`를 선택한다.
plan 완료 후 Summary의 리소스 작업과 commit 변경을 확인하고, `koosco`가
Review deployments → `terraform-apply` → Approve and deploy를 누르면 저장 plan을 적용한다.
plan에는 이 commit의 diff만이 아니라 마지막 apply 이후 main에 쌓인 미적용 변경과
drift 되돌리기가 함께 들어 있다. Summary는 update마다 바뀌는 속성 이름을 보여 주고 값은 숨긴다.
`aggregation/infra`, `raw/infra`도 선택할 수 있다. 변경 없음은 apply를 건너뛴다.
삭제/교체 plan은 차단한다. 단, 로컬 빌드용 `null_resource` 교체(aggregation Lambda 코드 변경)는 허용한다.
main 변경 또는 artifact 만료 시 새 실행이 필요하다.

승인 대기 중인 실행도 concurrency 그룹을 잡고 있어 새 실행은 시작되지 않고 대기한다.
만료되었거나 승인하지 않을 실행은 Review deployments에서 Reject한 뒤 새로 실행한다.
반면 apply가 진행 중인 실행은 취소하지 말고 완료를 확인한다. 로컬 apply와 동시에 실행하지 않는다.

설정: Environment `terraform-apply`의 required reviewer `koosco`, main 브랜치만 허용,
관리자 우회 금지. 기존 AWS Secrets와 `TF_VAR_ALERT_EMAIL`, 암호화용 `TF_PLAN_KEY`를 쓴다.
plan artifact는 암호화하여 1일 보관한다. 키를 회전하면 기존 실행 대신 새로 실행한다.
환경 설정을 삭제하면 승인 게이트도 사라지므로 유지해야 한다.
