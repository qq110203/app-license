'use strict';

/**
 * 生成 Ed25519 密钥对。
 *   private.pem  —— 只留在服务器，绝对不要提交到 git、不要打包进 app
 *   public.raw   —— 32 字节裸公钥，base64 后粘贴到 iOS 端
 *
 * 用法：npm run init-keys
 * 已存在则拒绝覆盖（防止把线上密钥冲掉）。
 */

const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');

const dir = path.join(__dirname, '..', 'keys');
const privPath = path.join(dir, 'private.pem');
const pubPath = path.join(dir, 'public.raw');

if (fs.existsSync(privPath)) {
  // 幂等：重复执行不覆盖线上密钥，只把已有公钥打印出来
  const raw = fs.readFileSync(pubPath);
  console.log('检测到已有密钥，跳过生成。');
  console.log('当前公钥（粘贴到 ios/License/LicenseToken.swift 的 publicKeyBase64）：');
  console.log(raw.toString('base64'));
  process.exit(0);
}

fs.mkdirSync(dir, { recursive: true });

const { privateKey, publicKey } = crypto.generateKeyPairSync('ed25519');

fs.writeFileSync(privPath, privateKey.export({ format: 'pem', type: 'pkcs8' }), { mode: 0o600 });
// SPKI DER = 12 字节前缀 + 32 字节裸公钥
const spki = publicKey.export({ format: 'der', type: 'spki' });
const raw = spki.subarray(spki.length - 32);
fs.writeFileSync(pubPath, raw);

console.log('已生成：');
console.log('  私钥 ' + privPath + '（仅服务端保留）');
console.log('  公钥 ' + pubPath);
console.log('');
console.log('把下面这行 base64 填到 ios/License/LicenseToken.swift 的 publicKeyBase64：');
console.log(raw.toString('base64'));
