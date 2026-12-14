'use strict';

const path = require('node:path');
const fs = require('node:fs');
const crypto = require('node:crypto');
const Database = require('better-sqlite3');

const DB_FILE = process.env.DB_FILE || path.join(__dirname, '..', 'data', 'license.db');
fs.mkdirSync(path.dirname(DB_FILE), { recursive: true });

const db = new Database(DB_FILE);
db.pragma('journal_mode = WAL');

db.exec(`
CREATE TABLE IF NOT EXISTS codes (
  code             TEXT PRIMARY KEY,
  plan             TEXT NOT NULL,              -- 套餐，如 pro / pro-max
  days             INTEGER NOT NULL,           -- 每张码的有效天数
  status           TEXT NOT NULL DEFAULT 'unused', -- unused | activated | revoked
  device           TEXT,                       -- 绑定的设备指纹哈希
  activated_at     INTEGER,
  expire_at        INTEGER,                    -- 秒级时间戳
  transfer_count   INTEGER NOT NULL DEFAULT 0,
  last_transfer_at INTEGER,
  note             TEXT,
  created_at       INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_codes_device ON codes(device);
`);

// ---------- 注册码 ----------
// 去掉易混淆字符（0/O/1/I）的 Base32 字母表
const ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
const CODE_BODY_LEN = 19; // + 末位校验字符 = 20
const CHECK_SECRET = process.env.CODE_CHECK_SECRET || 'change-me-code-check-secret';

function randomBody(len) {
  const bytes = crypto.randomBytes(len * 2);
  let out = '';
  for (let i = 0; i < len; i++) out += ALPHABET[bytes[i] % ALPHABET.length];
  return out;
}

function checkChar(body) {
  const mac = crypto.createHmac('sha256', CHECK_SECRET).update(body).digest();
  return ALPHABET[mac[0] % ALPHABET.length];
}

/** 生成一张形如 XXXXX-XXXXX-XXXXX-XXXXX 的注册码 */
function newCode() {
  const body = randomBody(CODE_BODY_LEN);           // 19 位
  const full = body + checkChar(body);             // 20 位
  return full.match(/.{1,5}/g).join('-');           // 5 组，每组 4-5 位
}

/** 规范化用户输入：去掉分隔符、转大写 */
function normalizeCode(input) {
  return String(input || '').toUpperCase().replace(/[^A-Z0-9]/g, '');
}

/** 本地快速校验：长度 + 校验字符（不做数据库查询） */
function isWellFormed(input) {
  const c = normalizeCode(input);
  if (c.length !== CODE_BODY_LEN + 1) return false;
  const body = c.slice(0, CODE_BODY_LEN);
  for (const ch of c) if (!ALPHABET.includes(ch)) return false;
  return checkChar(body) === c.slice(-1);
}

/** 格式化为 5 组便于展示 */
function pretty(code) {
  const c = normalizeCode(code);
  return c.match(/.{1,5}/g)?.join('-') ?? c;
}

function batchCreate({ count, plan, days, note }) {
  const now = Math.floor(Date.now() / 1000);
  const insert = db.prepare(
    `INSERT INTO codes (code, plan, days, status, note, created_at) VALUES (?, ?, ?, 'unused', ?, ?)`
  );
  const created = [];
  const tx = db.transaction(() => {
    for (let i = 0; i < count; i++) {
      let code;
      // 库里统一存无分隔符的规范形式，展示时再用 pretty() 加分隔符
      do { code = normalizeCode(newCode()); } while (db.prepare('SELECT 1 FROM codes WHERE code = ?').get(code));
      insert.run(code, plan, days, note || null, now);
      created.push(code);
    }
  });
  tx();
  return created;
}

// ---------- 查询 ----------
const getCode = (code) => db.prepare('SELECT * FROM codes WHERE code = ?').get(normalizeCode(code));

/**
 * 分页 + 筛选查询。
 * @param {{limit?:number, offset?:number, status?:string, q?:string}} opts
 * q 同时匹配注册码（忽略分隔符）、设备指纹前缀、备注
 */
function listCodes({ limit = 100, offset = 0, status = null, q = null } = {}) {
  const where = [];
  const args = [];
  if (status) { where.push('status = ?'); args.push(status); }
  if (q) {
    where.push('(code LIKE ? OR device LIKE ? OR note LIKE ?)');
    const like = `%${String(q).trim()}%`;
    args.push(`%${normalizeCode(q)}%`, like, like);
  }
  const w = where.length ? 'WHERE ' + where.join(' AND ') : '';
  const rows = db
    .prepare(`SELECT * FROM codes ${w} ORDER BY created_at DESC LIMIT ? OFFSET ?`)
    .all(...args, limit, offset);
  const total = db.prepare(`SELECT COUNT(*) AS n FROM codes ${w}`).get(...args).n;
  return { rows, total };
}

const countByStatus = () =>
  db.prepare('SELECT status, COUNT(*) AS n FROM codes GROUP BY status').all();

function markActivated(code, device, expireAt) {
  const now = Math.floor(Date.now() / 1000);
  db.prepare(
    `UPDATE codes SET status='activated', device=?, activated_at=?, expire_at=? WHERE code=?`
  ).run(device, now, expireAt, code);
}

function extendExpiry(code, expireAt) {
  db.prepare('UPDATE codes SET expire_at=? WHERE code=?').run(expireAt, code);
}

/** 未使用的卡密没有 expire_at，调整的是激活后的有效天数 */
function adjustDays(code, deltaDays) {
  db.prepare('UPDATE codes SET days = MAX(1, days + ?) WHERE code = ?').run(deltaDays, code);
}

function rebind(code, device, expireAt) {
  const now = Math.floor(Date.now() / 1000);
  db.prepare(
    `UPDATE codes SET device=?, expire_at=?, transfer_count=transfer_count+1, last_transfer_at=? WHERE code=?`
  ).run(device, expireAt, now, code);
}

function revoke(code, reason) {
  db.prepare(`UPDATE codes SET status='revoked', note=? WHERE code=?`).run(reason || null, normalizeCode(code));
}

module.exports = {
  db, newCode, normalizeCode, isWellFormed, pretty, batchCreate,
  getCode, listCodes, countByStatus, markActivated, extendExpiry, adjustDays, rebind, revoke
};
