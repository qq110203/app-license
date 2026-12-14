# 卡密授权系统 常用操作
# 依赖：make + node（本地开发）；docker + docker compose（部署）
# 用法：make help

SHELL := /bin/sh
.RECIPEPREFIX = >

COUNT ?= 50
PLAN  ?= pro
DAYS  ?= 365
NOTE  ?=

.DEFAULT_GOAL := help

help:
> @echo "make init        初始化：补齐 server/.env 与密钥（幂等，可重复执行）"
> @echo "make dev         本地直接跑（不装 docker），监听 8787"
> @echo "make pubkey      打印客户端要用的公钥"
> @echo "make codes       出码，示例：make codes COUNT=100 DAYS=365 NOTE=首批"
> @echo "make up          容器启动（仅应用，HTTP）"
> @echo "make up-tls      容器启动 + Caddy 自动 HTTPS（需先填 .env）"
> @echo "make logs        跟踪应用日志"
> @echo "make ps          查看容器状态"
> @echo "make down        停止（保留数据和密钥卷）"
> @echo "make backup      备份数据库到当前目录"
> @echo "make hash        生成管理台密码哈希，示例：make hash PASS='你的密码'"

init:
> @cd server && { [ -f .env ] || cp .env.example .env; }
> @cd server && node scripts/init-keys.js
> @echo "初始化完成。管理台 token 在 server/.env 的 ADMIN_TOKEN"

dev:
> @cd server && npm start

pubkey:
> @cd server && node -e "process.stdout.write(require('./src/license').publicKeyRawBase64() + '\n')"

codes:
> @cd server && node --env-file-if-exists=.env scripts/gen-codes.js \
>   --count $(COUNT) --plan $(PLAN) --days $(DAYS) $(if $(NOTE),--note "$(NOTE)",)

up:
> @docker compose up -d --build
> @echo "应用已启动：http://127.0.0.1:8787/admin-ui（管理台）"

up-tls:
> @docker compose --profile tls up -d --build
> @echo "已带 HTTPS 启动，证书申请结果见 make logs-caddy"

logs:
> @docker compose logs -f --tail 100 license

logs-caddy:
> @docker compose logs -f --tail 100 caddy

ps:
> @docker compose ps

down:
> @echo "注意：不要加 -v，-v 会删卷（= 删数据库和私钥）"
> @docker compose down

backup:
> @mkdir -p backup
> @docker run --rm -v app-license-data:/data -v "$$PWD/backup":/backup alpine \
>   sh -c 'cp /data/license.db /backup/license-$$(date +%Y%m%d-%H%M).db && ls -l /backup'

hash:
> @docker run --rm caddy:2-alpine caddy hash-password --plaintext '$(PASS)'
