#!/usr/bin/env bash
#
# 在 macOS 上生成「未签名 IPA」，签名由你自己完成。
#
# 依赖：
#   - macOS + Xcode（xcode-select --install 或装完整 Xcode）
#   - 可选 xcodegen：brew install xcodegen（用来从 project.yml 生成 .xcodeproj）
#
# 用法：
#   ./build-ipa.sh
#   SCHEME=LicenseDemo CONFIG=Release ./build-ipa.sh
#
set -euo pipefail

SCHEME="${SCHEME:-LicenseDemo}"
CONFIG="${CONFIG:-Release}"
OUT="${OUT:-${SCHEME}-unsigned.ipa}"

cd "$(dirname "$0")"

if [ ! -d "${SCHEME}.xcodeproj" ]; then
  if command -v xcodegen >/dev/null 2>&1; then
    echo "==> 未找到工程文件，用 xcodegen 生成"
    xcodegen generate
  else
    echo "缺少 ${SCHEME}.xcodeproj，且未安装 xcodegen。" >&2
    echo "执行：brew install xcodegen  （或自己在 Xcode 里新建工程把源码拖进去）" >&2
    exit 1
  fi
fi

echo "==> 编译（关闭签名）"
xcodebuild \
  -project "${SCHEME}.xcodeproj" \
  -scheme "${SCHEME}" \
  -configuration "${CONFIG}" \
  -sdk iphoneos \
  -derivedDataPath build \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=NO \
  clean build

APP="build/Build/Products/${CONFIG}-iphoneos/${SCHEME}.app"
if [ ! -d "${APP}" ]; then
  echo "编译产物不存在：${APP}" >&2
  echo "检查一下 target 名是否和 SCHEME 一致。" >&2
  exit 1
fi

echo "==> 打包 IPA"
rm -rf Payload "${OUT}"
mkdir -p Payload
cp -R "${APP}" Payload/
zip -qry "${OUT}" Payload
rm -rf Payload

echo ""
echo "完成：${OUT}（$(du -h "${OUT}" | cut -f1)，未签名）"
echo ""
echo "下一步自己签名："
echo "  · 只有 Apple ID（免费 7 天）→ Sideloadly / AltStore，直接拖 IPA 进去"
echo "  · 有开发者证书        → codesign -f -s \"证书名\" 或 Apple Configurator 2"
echo "  · 企业证书分发        → 先重签，再配 manifest.plist 做 OTA 安装"
