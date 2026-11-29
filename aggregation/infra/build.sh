#!/usr/bin/env bash
# Lambda 배포 zip(build/lambda.zip)을 만든다.
# null_resource.lambda_build 와 terraform-apply.yml 의 apply job 이 같이 쓴다.
# null_resource 는 소스 해시가 바뀔 때만 돌므로, zip 이 없는 곳(새 clone, Actions runner)에서
# Lambda 만 다시 만들어야 하면 apply 전에 이 스크립트를 직접 돌린다.
#
# jsonschema(+ 네이티브 의존성 rpds-py)는 Lambda 런타임 기본 제공이 아니므로
# arm64/py3.13 대상 wheel 을 vendor 해 zip 에 포함한다. boto3 는 런타임 제공이라 제외.
set -euo pipefail
cd "$(dirname "$0")"

src=../src
pkg=build/pkg

rm -rf "$pkg" build/lambda.zip
mkdir -p "$pkg"
cp -R "$src/." "$pkg/"
rm -f "$pkg/requirements.txt"
python3 -m pip install \
  -r "$src/requirements.txt" \
  --target "$pkg" \
  --platform manylinux2014_aarch64 \
  --implementation cp \
  --python-version 3.13 \
  --only-binary=:all: \
  --upgrade
find "$pkg" -type d -name "__pycache__" -prune -exec rm -rf {} +
find "$pkg" -type f -name "*.pyc" -delete
(cd "$pkg" && zip -qr -X ../lambda.zip .)
