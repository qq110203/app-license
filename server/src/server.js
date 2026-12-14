'use strict';

const express = require('express');
const crypto = require('node:crypto');
const path = require('node:path');
const store = require('./store');
const license = require('./license');

const PORT = Number(process.env.PORT || 8787);
const ADMIN_TOKEN = process.env.ADMIN_TOKEN || '';
const MAX_TRANSFERS = Number(process.env.MAX_TRANSFERS || 1);
const TRANSFER_COOLDOWN_DAYS = Number(process.env.TRANSFER_COOLDOWN_DAYS || 90);
const MIN_CLIENT_VERSION = process.env.MIN_CLIENT_VERSION || '1.0.0';

if (!ADMIN_TOKEN) {
  console.warn('[warn] 未设置 ADMIN_TOKEN，管理接口将全部拒绝访问');
}

const app = express();
app.use(express.json({ limit: '16kb' }));

// ---------- 简易限流：同一 IP 每分钟 20 次 ----------
const buckets = new Map();
app.use((req, res, next) => {
  const ip = req.ip;
  const now = Date.now();
  const b = buckets.get(ip) || { count: 0, reset: now + 60_000 };
  if (now > b.reset) { b.count = 0; b.reset = now + 60_000; }
  b.count += 1;
  buckets.set(ip, b);
  if (b.count > 20) return res.status(429).json({ ok: false, error: 'rate_limited' });
  next();
});

const nowSec = () => Math.floor(Date.now() / 1000);
const isDeviceHash = (s) => typeof s === 'string' && /^[0-9a-f]{64}$/.test(s);

function fail(res, status, error, extra = {}) {
  return res.status(status).json({ ok: false, error, ...extra });
}

function buildToken(code, plan) {
  return license.issue({
    code: code.code,
    device: code.device,
    plan,
    iat: nowSec(),
    exp: code.expire_at,
    ver: 1
  });
}

// ---------- 激活 ----------
app.post('/v1/activate', (req, res) => {
  const { code: rawCode, device, bundle, version } = req.body || {};
  if (!isDeviceHash(device)) return fail(res, 400, 'bad_device');
  if (!rawCode) return fail(res, 400, 'bad_code');

  const code = store.getCode(rawCode);
  if (!code) return fail(res, 404, 'code_not_found');
  if (code.status === 'revoked') return fail(res, 403, 'code_revoked');

  if (code.status === 'unused') {
    const expireAt = nowSec() + code.days * 86400;
    store.markActivated(code.code, device, expireAt);
    const fresh = store.getCode(code.code);
    return res.json({
      ok: true,
      token: buildToken(fresh, fresh.plan),
      exp: fresh.expire_at,
      plan: fresh.plan
    });
  }

  // 已激活：只允许同一设备重新拉取（重装 app、换机后重新登录）
  if (code.device !== device) {
    return fail(res, 409, 'device_mismatch', { hint: '可调用 /v1/transfer 或联系客服解绑' });
  }
  if (code.expire_at <= nowSec()) return fail(res, 403, 'expired', { exp: code.expire_at });

  return res.json({
    ok: true,
    token: buildToken(code, code.plan),
    exp: code.expire_at,
    plan: code.plan
  });
});

// ---------- 续期 ----------
app.post('/v1/renew', (req, res) => {
  const { code: rawCode, device } = req.body || {};
  if (!isDeviceHash(device)) return fail(res, 400, 'bad_device');

  const code = store.getCode(rawCode);
  if (!code) return fail(res, 404, 'code_not_found');
  if (code.status === 'revoked') return fail(res, 403, 'code_revoked');
  if (code.status !== 'activated') return fail(res, 403, 'not_activated');
  if (code.device !== device) return fail(res, 409, 'device_mismatch');
  if (code.expire_at <= nowSec()) return fail(res, 403, 'expired', { exp: code.expire_at });

  return res.json({
    ok: true,
    token: buildToken(code, code.plan),
    exp: code.expire_at,
    plan: code.plan
  });
});

// ---------- 换机 / 解绑 ----------
app.post('/v1/transfer', (req, res) => {
  const { code: rawCode, device, reason } = req.body || {};
  if (!isDeviceHash(device)) return fail(res, 400, 'bad_device');

  const code = store.getCode(rawCode);
  if (!code) return fail(res, 404, 'code_not_found');
  if (code.status === 'revoked') return fail(res, 403, 'code_revoked');
  if (code.status !== 'activated') return fail(res, 403, 'not_activated');
  if (code.transfer_count >= MAX_TRANSFERS) return fail(res, 403, 'transfer_limit');

  const cooldown = TRANSFER_COOLDOWN_DAYS * 86400;
  if (code.last_transfer_at && nowSec() - code.last_transfer_at < cooldown) {
    return fail(res, 403, 'transfer_cooldown');
  }

  store.rebind(code.code, device, code.expire_at);
  const fresh = store.getCode(code.code);
  console.log(`[transfer] ${code.code} ${code.device?.slice(0, 8)} -> ${device.slice(0, 8)} reason=${reason || '-'}`);
  return res.json({
    ok: true,
    token: buildToken(fresh, fresh.plan),
    exp: fresh.expire_at,
    plan: fresh.plan
  });
});

// ---------- 客户端的吊销查询（可选，用于强制下线） ----------
app.get('/v1/status', (req, res) => {
  const code = store.getCode(req.query.code);
  if (!code) return fail(res, 404, 'code_not_found');
  if (code.status === 'revoked') return fail(res, 403, 'code_revoked');
  return res.json({ ok: true, status: code.status, exp: code.expire_at, plan: code.plan });
});

// ---------- 健康检查 ----------
app.get('/healthz', (_req, res) => res.json({ ok: true, ts: nowSec() }));

// ---------- 管理台页面（静态文件本身不含密钥，数据接口仍需 token） ----------
app.get(['/admin-ui', '/admin-ui/'], (_req, res) => {
  res.sendFile(path.join(__dirname, '..', 'public', 'admin.html'));
});

// ---------- 管理接口 ----------
const admin = express.Router();
admin.use((req, res, next) => {
  const t = req.get('x-admin-token') || '';
  const a = Buffer.from(t);
  const b = Buffer.from(ADMIN_TOKEN);
  if (!ADMIN_TOKEN || a.length !== b.length || !crypto.timingSafeEqual(a, b)) {
    return res.status(401).json({ ok: false, error: 'unauthorized' });
  }
  next();
});

admin.post('/codes', (req, res) => {
  const count = Math.min(Number(req.body?.count || 1), 500);
  const plan = String(req.body?.plan || 'pro');
  const days = Number(req.body?.days || 365);
  const note = req.body?.note ? String(req.body.note) : null;
  if (!Number.isFinite(days) || days <= 0) return fail(res, 400, 'bad_days');
  const codes = store.batchCreate({ count, plan, days, note });
  res.json({ ok: true, count: codes.length, codes: codes.map(store.pretty) });
});

admin.get('/codes', (req, res) => {
  const limit = Math.min(Number(req.query.limit || 50), 200);
  const offset = Math.max(Number(req.query.offset || 0), 0);
  const status = ['unused', 'activated', 'revoked'].includes(req.query.status) ? req.query.status : null;
  const q = req.query.q ? String(req.query.q).slice(0, 64) : null;
  const { rows, total } = store.listCodes({ limit, offset, status, q });
  res.json({ ok: true, data: rows, total, limit, offset, stats: store.countByStatus() });
});

admin.post('/codes/:code/revoke', (req, res) => {
  store.revoke(req.params.code, req.body?.reason);
  res.json({ ok: true });
});

admin.post('/codes/:code/extend', (req, res) => {
  const code = store.getCode(req.params.code);
  if (!code) return fail(res, 404, 'code_not_found');
  const days = Number(req.body?.days || 30);
  if (!Number.isFinite(days) || days === 0) return fail(res, 400, 'bad_days');

  if (code.status === 'unused') {
    // 还没激活：没有到期时间，改的是激活后的有效天数
    store.adjustDays(code.code, days);
  } else {
    store.extendExpiry(code.code, Math.max(code.expire_at || nowSec(), nowSec()) + days * 86400);
  }
  res.json({ ok: true, data: store.getCode(code.code) });
});

app.use('/admin', admin);

app.use((err, _req, res, _next) => {
  console.error('[error]', err);
  res.status(500).json({ ok: false, error: 'server_error' });
});

app.listen(PORT, () => {
  console.log(`license server listening on :${PORT}`);
  console.log(`public key (base64 raw, 粘贴到 iOS 端 LicenseToken.swift): ${license.publicKeyRawBase64()}`);
  console.log(`min client version: ${MIN_CLIENT_VERSION}`);
});
