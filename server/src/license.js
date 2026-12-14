'use strict';

/**
 * License 签发：Ed25519。
 * 私钥只在服务端（server/keys/private.pem），客户端只编译进 32 字节公钥。
 * 别人拿到 app 二进制也推不出签发能力，这是整套方案唯一的安全来源。
 */

const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');

const KEY_DIR = path.join(__dirname, '..', 'keys');
const PRIVATE_PEM = path.join(KEY_DIR, 'private.pem');
const PUBLIC_RAW = path.join(KEY_DIR, 'public.raw');

let cachedKey = null;

function loadPrivateKey() {
  if (cachedKey) return cachedKey;
  if (!fs.existsSync(PRIVATE_PEM)) {
    throw new Error(`缺少私钥 ${PRIVATE_PEM}，请先执行: npm run init-keys`);
  }
  cachedKey = crypto.createPrivateKey(fs.readFileSync(PRIVATE_PEM));
  return cachedKey;
}

/**
 * 签发 token：<base64url(payload)>.<base64url(signature)>
 * 签名对象是 base64url(payload) 这段 ASCII 字节，
 * 客户端必须对收到的原样字符串验签，不能自己重新序列化 JSON。
 */
function issue(payload) {
  const b64 = Buffer.from(JSON.stringify(payload), 'utf8').toString('base64url');
  const sig = crypto.sign(null, Buffer.from(b64, 'utf8'), loadPrivateKey());
  return `${b64}.${sig.toString('base64url')}`;
}

/** 仅供自测，客户端不要用 */
function verifyWithServerKey(token) {
  const [b64, sigB64] = String(token).split('.');
  if (!b64 || !sigB64) return false;
  const pub = crypto.createPublicKey(loadPrivateKey());
  return crypto.verify(
    null,
    Buffer.from(b64, 'utf8'),
    pub,
    Buffer.from(sigB64, 'base64url')
  );
}

/** 取 32 字节裸公钥（给 iOS 端硬编码用） */
function publicKeyRawBase64() {
  if (!fs.existsSync(PUBLIC_RAW)) throw new Error('缺少 keys/public.raw，请先 npm run init-keys');
  return fs.readFileSync(PUBLIC_RAW).toString('base64');
}

module.exports = { issue, verifyWithServerKey, publicKeyRawBase64, KEY_DIR };
