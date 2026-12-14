#!/bin/sh
# 容器入口：首次启动自动生成 Ed25519 密钥对，之后直接启动服务。
set -e

mkdir -p /app/keys /app/data

if [ ! -f /app/keys/private.pem ]; then
  echo "[entrypoint] 未找到密钥，首次启动生成 Ed25519 密钥对…"
  node scripts/init-keys.js
else
  echo "[entrypoint] 已存在密钥，跳过生成"
fi

echo "[entrypoint] 客户端要用的公钥（粘贴到 LicenseToken.swift 的 publicKeyBase64）："
node -e "process.stdout.write(require('./src/license').publicKeyRawBase64() + '\n')"

exec "$@"
