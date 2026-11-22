# canton-lens (ZabPay 익스플로러) — 서버에서 빌드해 정적 파일은 웹 루트에, 백엔드는 PM2 로
#
# 이 Makefile 은 ZabPay 배포용 포크(dsrvlabs/zabpay-canton-lens)에만 있다. 원본
# (dsrvlabs/canton-lens)에는 없다.
#
# 운영 서버는 원본의 Docker Compose 절차를 쓰지 않는다. 지금 서버가 도는 방식 그대로다:
#
#   프론트   서버에서 빌드한 정적 파일을 웹 루트(WEB_ROOT)에 놓는다. 웹 서버가 그 파일을 직접
#            내보내므로 띄우거나 재시작할 프로세스가 없다. VITE_* 값은 빌드할 때 묶음에 박힌다.
#   백엔드   빌드 단계가 없다. Node 가 소스를 바로 실행하고, PM2 가 띄워 둔다.
#            설정은 apps/backend/.env — fetch-secrets 가 AWS Secrets Manager 에서 받아 만든다.
#
# 배포 순서:
#   make fetch-secrets SECRET_ID=<이름|ARN>   백엔드 설정 받기
#   make install                              의존성 설치
#   make build                                프론트 빌드 (apps/frontend/dist)
#   make install-frontend                     빌드 결과를 웹 루트로
#   make restart                              백엔드 재시작
#   make check                                백엔드 응답 확인

.PHONY: fetch-secrets install build install-frontend start stop restart ps logs check clean help

.DEFAULT_GOAL := help

# pnpm 실행 방법. 운영 서버에는 pnpm 이 따로 없고 Node 에 딸린 corepack 만 있다 — corepack 이
# package.json 의 packageManager 에 적힌 버전을 받아 실행한다. pnpm 이 직접 깔린 곳에서는
# `make … PNPM=pnpm` 으로 넘긴다.
PNPM ?= corepack pnpm
# corepack 이 pnpm 을 처음 받을 때 묻는 확인 질문을 건너뛴다 (배포 훅에는 답할 사람이 없다).
export COREPACK_ENABLE_DOWNLOAD_PROMPT := 0

# 프론트 묶음에 박히는 값. 둘 다 공개 설정이고 비밀이 아니다.
VITE_AUTH_MODE ?= shared-identity
VITE_PUBLIC_URL ?= https://lens.app.zab.cash/

DIST_DIR := apps/frontend/dist
WEB_ROOT ?= /var/www/canton-lens
# 웹 루트에 쓸 때 붙이는 명령. 배포 계정이 웹 루트를 직접 쓸 수 있으면 `SUDO=` 로 비운다.
SUDO ?= sudo

SECRET_ID ?=
PM2_CONFIG := ecosystem.canton-lens.config.cjs
PM2_APP := canton-lens-backend
# 백엔드가 토큰 없이, 원장에 닿지 않고 답하는 주소. 포트는 apps/backend/.env 의 API_PORT 와 같아야 한다.
CHECK_URL ?= http://127.0.0.1:7600/openapi.json

## Setup
fetch-secrets: ## Secrets Manager → apps/backend/.env (SECRET_ID=<이름|ARN> 필요)
	@test -n "$(SECRET_ID)" || { echo "fetch-secrets: SECRET_ID 필요 (make fetch-secrets SECRET_ID=<arn>)"; exit 1; }
	./tools/fetch-secrets.sh "$(SECRET_ID)"

install: ## 의존성 설치 (프론트 빌드 도구 포함)
	@# CI=true: 기존 node_modules 를 지우고 다시 깔아야 할 때 pnpm 이 묻는 확인 질문을 건너뛴다.
	@# 답할 사람이 없는 배포 훅에서는 그 질문에서 설치가 중단된다.
	CI=true $(PNPM) install --frozen-lockfile

## Frontend
build: ## 프론트 빌드 → $(DIST_DIR)
	VITE_AUTH_MODE='$(VITE_AUTH_MODE)' VITE_PUBLIC_URL='$(VITE_PUBLIC_URL)' $(PNPM) --filter @canton-lens/frontend build
	@test -f $(DIST_DIR)/index.html || { echo "build: $(DIST_DIR)/index.html 없음"; exit 1; }
	@echo "build: ok (VITE_AUTH_MODE=$(VITE_AUTH_MODE), VITE_PUBLIC_URL=$(VITE_PUBLIC_URL))"

install-frontend: ## 빌드 결과를 WEB_ROOT 로 옮긴다 (빌드에 없는 예전 파일은 지운다)
	@test -f $(DIST_DIR)/index.html || { echo "install-frontend: $(DIST_DIR)/index.html 없음 — build 먼저"; exit 1; }
	@case '$(WEB_ROOT)' in \
	  /|'') echo "install-frontend: WEB_ROOT 가 비었거나 / 다"; exit 1 ;; \
	  /*) ;; \
	  *) echo "install-frontend: WEB_ROOT 는 절대 경로여야 한다: $(WEB_ROOT)"; exit 1 ;; \
	esac
	@test -d '$(WEB_ROOT)' || { echo "install-frontend: WEB_ROOT 없음: $(WEB_ROOT)"; exit 1; }
	$(SUDO) rsync -a --delete $(DIST_DIR)/ '$(WEB_ROOT)/'
	@echo "install-frontend: $(DIST_DIR) → $(WEB_ROOT)"

## Backend (PM2)
start: ## 백엔드 기동
	@test -f apps/backend/.env || { echo "start: apps/backend/.env 없음 — fetch-secrets 먼저"; exit 1; }
	pm2 start $(PM2_CONFIG)

stop: ## 백엔드 정지
	pm2 stop $(PM2_APP)

restart: ## 백엔드 재시작 — 설정이나 코드가 바뀐 뒤
	@test -f apps/backend/.env || { echo "restart: apps/backend/.env 없음 — fetch-secrets 먼저"; exit 1; }
	pm2 restart $(PM2_CONFIG)

## Inspect
ps: ## PM2 상태
	pm2 describe $(PM2_APP)

logs: ## 백엔드 로그 (follow)
	pm2 logs $(PM2_APP)

check: ## 백엔드가 응답하는지 확인 (CHECK_URL)
	@ok=0; \
	for i in 1 2 3 4 5 6 7 8 9 10; do \
	  if curl -fsS -o /dev/null '$(CHECK_URL)'; then ok=1; break; fi; \
	  sleep 3; \
	done; \
	test $$ok -eq 1 || { echo "check: $(CHECK_URL) 응답 없음"; exit 1; }; \
	echo "check: ok $(CHECK_URL)"

clean: ## 프론트 빌드 결과 삭제 (웹 루트는 건드리지 않는다)
	rm -rf apps/frontend/dist

## Help
help: ## 도움말
	@echo ""
	@echo "canton-lens (ZabPay 익스플로러)"
	@echo ""
	@echo "Usage:"
	@echo "  make <target> [SECRET_ID=<id>] [PNPM=<pnpm 실행 방법>] [WEB_ROOT=<경로>] [SUDO=]"
	@echo ""
	@echo "배포 순서:"
	@echo "  fetch-secrets → install → build → install-frontend → restart → check"
	@echo ""
	@echo "Targets:"
	@awk 'BEGIN {FS = ":.*##"} /^[a-zA-Z_-]+:.*?##/ { printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2 }' $(MAKEFILE_LIST)
	@echo ""
