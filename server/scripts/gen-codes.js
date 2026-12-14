'use strict';

/**
 * 批量生成注册码并写入数据库。
 *
 * 用法：
 *   node scripts/gen-codes.js --count 50 --plan pro --days 365 --note "2026双12首批"
 *   node scripts/gen-codes.js 50            # 简写：数量 50，默认 pro / 365 天
 *
 * 输出：终端打印 + 同目录生成 codes-<时间戳>.csv，可直接给客服/发卡平台导入。
 */

const fs = require('node:fs');
const path = require('node:path');
const store = require('../src/store');

function arg(name, fallback) {
  const i = process.argv.indexOf(`--${name}`);
  return i > -1 ? process.argv[i + 1] : fallback;
}

const count = Number(arg('count', process.argv[2] || 1));
const plan = arg('plan', 'pro');
const days = Number(arg('days', 365));
const note = arg('note', null);

if (!Number.isInteger(count) || count <= 0 || count > 500) {
  console.error('count 必须是 1-500 的整数');
  process.exit(1);
}
if (!Number.isFinite(days) || days <= 0) {
  console.error('days 必须是正数');
  process.exit(1);
}

const codes = store.batchCreate({ count, plan, days, note });

const stamp = new Date().toISOString().replace(/[:.]/g, '-');
const out = path.join(__dirname, '..', `codes-${stamp}.csv`);
fs.writeFileSync(out, ['code,plan,days,note', ...codes.map((c) => `${c},${plan},${days},"${note || ''}"`)].join('\n'), 'utf8');

console.log(`已生成 ${codes.length} 张（plan=${plan}, days=${days}）：`);
codes.forEach((c) => console.log('  ' + store.pretty(c)));
console.log('\nCSV: ' + out);
