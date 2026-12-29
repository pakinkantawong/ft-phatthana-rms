// Owner-run setup. Existing passwords stay unchanged; new passwords come from hidden prompts.
import argon2 from 'argon2';
import { randomUUID } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import { passwordProblem } from '../catalog.mjs';
import { askHidden } from './set-password.mjs';
export const accounts = [
  { username: '01', name: 'คุณเพลิน', role: 'manager' },
  { username: '02', name: 'คุณป้อม', role: 'staff' },
  { username: '03', name: 'คุณยุพิน', role: 'staff' },
  { username: '04', name: 'คุณอังคนา', role: 'staff' },
  { username: '05', name: 'คุณฟ้าย', role: 'staff' },
];
export async function setupShopUsers(pool, passwords = {}) {
  const c = await pool.connect();
  try {
    await c.query('BEGIN');
    await c.query("SELECT pg_advisory_xact_lock(hashtextextended('user-admin',0))");
    const current = (await c.query('SELECT id,username,name,role,active FROM users FOR UPDATE')).rows;
    const admin = current.find(u => u.username === '01' && u.role === 'manager' && u.active);
    if (!admin) throw Error('ต้องมีบัญชีผู้จัดการ 01 ที่ใช้งานได้ก่อน');
    const result = [];
    for (const account of accounts) {
      const old = current.find(u => u.username === account.username);
      if (old && (old.role !== account.role || !old.active))
        throw Error(`บัญชี ${account.username} มีตำแหน่งหรือสถานะต่างจากที่ยืนยัน กรุณาตรวจในหน้าบัญชีผู้ใช้ก่อน`);
      const id = old?.id ?? randomUUID();
      if (!old) {
        const problem = passwordProblem(passwords[account.username], account.username, account.role);
        if (problem) throw Error(`บัญชี ${account.username}: ${problem}`);
        const hash = await argon2.hash(passwords[account.username], { type: argon2.argon2id });
        await c.query('INSERT INTO users(id,username,name,role,password_hash) VALUES($1,$2,$3,$4,$5)',
          [id, account.username, account.name, account.role, hash]);
      } else if (old.name !== account.name) {
        await c.query('UPDATE users SET name=$2,version=version+1 WHERE id=$1', [id, account.name]);
      }
      if (!old || old.name !== account.name)
        await c.query('INSERT INTO audit_logs(actor,action,reference,details) VALUES($1,$2,$3,$4)',
          [admin.id, old ? 'user.updated' : 'user.created', id, JSON.stringify({ ...account, via: 'owner setup', passwordChanged: !old })]);
      result.push({ ...account, created: !old });
    }
    await c.query('COMMIT');
    return result;
  } catch (e) {
    await c.query('ROLLBACK');
    throw e;
  } finally { c.release(); }
}
if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const { createPool } = await import('../database.mjs');
  let pool;
  try {
    pool = createPool();
    const current = (await pool.query('SELECT username,name,role,active FROM users ORDER BY username')).rows;
    for (const a of accounts) {
      const old = current.find(u => u.username === a.username);
      console.log(`${a.username} ${a.name} (${a.role === 'manager' ? 'ผู้จัดการ' : 'พนักงาน'}): ${old ? 'ใช้บัญชีเดิม คงรหัสผ่านเดิม' : 'สร้างบัญชีใหม่'}`);
    }
    if (!process.argv.includes('--apply')) console.log('รายงานเท่านั้น ยังไม่มีการเปลี่ยนแปลง');
    else {
      const passwords = {};
      for (const a of accounts.filter(a => !current.some(u => u.username === a.username))) {
        const first = await askHidden(`ตั้งรหัสผ่าน ${a.role === 'manager' ? '8' : '6'} หลักขึ้นไปของ ${a.username} ${a.name}: `);
        if (first !== await askHidden('พิมพ์ซ้ำอีกครั้ง: ')) throw Error('รหัสผ่านไม่ตรงกัน ยังไม่มีการเปลี่ยนแปลง');
        const problem = passwordProblem(first, a.username, a.role);
        if (problem) throw Error(problem);
        passwords[a.username] = first;
      }
      const result = await setupShopUsers(pool, passwords);
      console.log(`ตั้งบัญชีเรียบร้อย ${result.length} คน สร้างใหม่ ${result.filter(u => u.created).length} คน`);
    }
  } catch (e) { console.error(e.message); process.exitCode = 1; }
  finally { await pool?.end(); }
}
