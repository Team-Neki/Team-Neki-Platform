# aggregation

일간 집계 데이터 수신·저장 컴포넌트.

- 설계: [HLD](../docs/hld/aggregation.md) · [LLD](../docs/lld/aggregation.md)
- 결정 배경: [ADR-0001](../docs/adr/0001-aggregation-storage-on-s3.md)

## 디렉토리 구조

```text
aggregation/
├── src/
│   ├── handler.py                          # Lambda 진입점
│   ├── requirements.txt                    # 런타임 의존성 (jsonschema)
│   └── schemas/
│       └── ga4-daily-report.v1.json        # 입력 페이로드 contract
├── tests/
│   ├── conftest.py
│   ├── requirements.txt                    # 개발 의존성 (pytest, moto)
│   ├── test_handler.py
│   └── fixtures/
│       └── valid_payload.json
├── infra/                                  # Terraform IaC
│   ├── main.tf                             # provider, S3 backend
│   ├── variables.tf
│   ├── outputs.tf
│   ├── s3.tf
│   ├── iam.tf
│   ├── logs.tf
│   ├── lambda.tf
│   ├── build.sh                            # Lambda zip 빌드 (null_resource, 승인 apply 공용)
│   ├── apigateway.tf
│   ├── budgets.tf                          # 계정 전체 AWS Budgets
│   └── terraform.tfvars.example
└── README.md
```

## 로컬 개발

```sh
# 의존성 (레포 루트에서)
python3 -m pip install -r aggregation/src/requirements.txt -r aggregation/tests/requirements.txt

# 테스트
pytest aggregation/tests -v
```

의존성을 `src/` 에 설치(`pip install -t src/`)하지 않는다. `build.sh` 가 `src/` 를 통째로 zip 에 복사하므로
로컬 플랫폼용 패키지가 Lambda zip 에 섞인다.

## 배포 (Terraform)

기본 경로는 Actions 의 승인 apply 다 ([README 의 "배포"](../README.md#배포), ADR-0005). 로컬에서 적용하려면
사람이 plan 을 보고 승인한 뒤에 한다.

```sh
cd aggregation/infra
cp terraform.tfvars.example terraform.tfvars   # alert_email 수정
terraform init
terraform plan
terraform apply
```

- state 는 `team-neki-log-production` 의 `terraform/state/aggregation.tfstate` 에 있다 (2026-06-09 에 로컬 state 에서 옮김)
- Lambda 코드가 바뀌면 `null_resource.lambda_build` 가 교체되며 `build.sh` 로 zip 을 다시 만든다. 빌드에는 `bash`, `python3` + `pip`, `zip`, 네트워크가 필요하다 ([LLD §9.1](../docs/lld/aggregation.md#91-lambda-코드-패키징-전략))
- zip 이 없는 상태에서 Lambda 만 다시 만들어야 하면 apply 전에 `bash build.sh` 를 먼저 돌린다 (위 절차처럼 `aggregation/infra` 에서. 레포 루트에서는 `bash aggregation/infra/build.sh`)

## 수동 셋업 절차 (Terraform 외)

| 항목 | 위치 | 시점 |
|---|---|---|
| GA4 property reporting timezone (KST) | Google Analytics 콘솔 | 최초 1회 |
| AWS Budgets 알림 이메일 confirm | 이메일함의 SNS subscription 확인 링크 | 첫 apply 직후 |
| GitHub Actions Secret `AGGREGATION_INGEST_URL` 등록 | GitHub repo settings (값은 `terraform output -raw api_endpoint`) | apply 후, Producer 첫 실행 전 |
| GitHub Actions Secret `TF_VAR_ALERT_EMAIL` 등록 | GitHub repo settings | 첫 PR CI 전 (PR plan 과 승인 apply 가 함께 사용) |

`AGGREGATION_INGEST_URL` 은 Shared Secret URL 이라 코드/PR/커밋에 적지 않는다.

## Producer 연동

GA4 일간 리포트 Producer(`scripts/ga_daily_report.py`)가 이 endpoint 로 POST 한다. 페이로드 구성과 재시도는
`scripts/ingest.py`(`build_payload`, `post_report`)에 있고, 동작은 [LLD §9.5](../docs/lld/aggregation.md#95-producer--ingest-전송-동작),
스키마는 `src/schemas/ga4-daily-report.v1.json` 또는 [LLD §3](../docs/lld/aggregation.md#3-payload-schema) 를 본다.
