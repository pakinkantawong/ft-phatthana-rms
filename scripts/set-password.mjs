import argon2 from 'argon2';
import { cleanUsername, passwordProblem } from '../catalog.mjs';

// Owner-run reset of one account's password (6-12 digits, a manager's 8-12). The password is typed at a hidden
// prompt, never passed as an argument, so it does not reach shell history or logs.
export async function setPassword(pool, name, password) {
  const username = cleanUsername(name);
  // The staff rule first; a manager's longer one once the account is read.
  const problem = passwordProblem(password, username);
  if (problem) throw new Error(problem);
  const hash = await argon2.hash(password, { type: argon2.argon2id });
  const c = await pool.connect();
  try {
    await c.query('BEGIN');
    const user = (
      await c.query('SELECT id,username,name,role,active FROM users WHERE username=$1 FOR UPDATE', [username])
    ).rows[0];
    if (!user) throw new Error(`ไม่พบบัญชี ${username}`);
    const short = passwordProblem(password, username, user.role);
    if (short) throw new Error(short);
    await c.query(
      'UPDATE users SET password_hash=$2,version=version+1,failed_logins=0,locked_until=NULL WHERE id=$1',
      [user.id, hash],
    );
    // Same rule as the app: a new password ends every existing session of the account.
    await c.query('DELETE FROM login_failures WHERE user_id=$1',[user.id]);
    const revoked = (await c.query('DELETE FROM sessions WHERE user_id=$1', [user.id])).rowCount;
    await c.query(
      "INSERT INTO audit_logs(actor,action,reference,details) VALUES($1,'user.password_reset',$2,$3)",
      [user.id, user.id, JSON.stringify({ via: 'local admin script', passwordChanged: true })],
    );
    await c.query('COMMIT');
    return { ...user, revoked };
  } catch (e) {
    await c.query('ROLLBACK');
    throw e;
  } finally {
    c.release();
  }
}

export function askHidden(question) {
  return new Promise((resolve, reject) => {
    const { stdin, stdout } = process;
    if (!stdin.isTTY) return reject(new Error('ต้องรันในหน้าต่าง terminal เพื่อพิมพ์รหัสผ่านโดยไม่แสดงบนจอ'));
    let value = '';
    const finish = () => {
      stdin.setRawMode(false);
      stdin.pause();
      stdin.off('data', onData);
      stdout.write('\n');
    };
    function onData(chunk) {
      for (const ch of chunk) {
        if (ch === '\r' || ch === '\n') {
          finish();
          return resolve(value);
        }
        if (ch === '\u0003') {
          finish();
          return reject(new Error('ยกเลิก'));
        }
        if (ch === '\u007f' || ch === '\b') value = value.slice(0, -1);
        else value += ch;
      }
    }
    stdout.write(question);
    stdin.setRawMode(true);
    stdin.setEncoding('utf8');
    stdin.resume();
    stdin.on('data', onData);
  });
}

if (process.argv[1]?.endsWith('set-password.mjs')) {
  const { createPool } = await import('../database.mjs');
  let pool;
  try {
    pool = createPool();
    console.log(`ฐานข้อมูล: ${new URL(process.env.DATABASE_URL).hostname}`);
    const username = process.argv[2];
    if (!username) {
      for (const u of (await pool.query('SELECT username,name,role,active FROM users ORDER BY username'))
        .rows)
        console.log(
          `${u.username}\t${u.name}\t${u.role === 'manager' ? 'ผู้จัดการ' : 'พนักงาน'}\t${u.active ? 'ใช้งาน' : 'ปิดบัญชี'}`,
        );
      console.log('ระบุรหัสพนักงานต่อท้ายคำสั่งเพื่อตั้งรหัสผ่านใหม่');
    } else {
      const first = await askHidden(`รหัสผ่านใหม่ (ตัวเลข 6–12 หลัก ผู้จัดการ 8–12 หลัก) ของรหัสพนักงาน ${username} (ไม่แสดงบนจอ): `);
      if (first !== (await askHidden('พิมพ์ซ้ำอีกครั้ง: ')))
        throw new Error('รหัสผ่านสองครั้งไม่ตรงกัน ไม่มีการเปลี่ยนแปลง');
      const user = await setPassword(pool, username, first);
      console.log(
        `เปลี่ยนรหัสผ่านของ ${user.username} (${user.name}) แล้ว ยกเลิกเซสชันเดิม ${user.revoked} รายการ${user.active ? '' : ' — บัญชีนี้ยังปิดอยู่'}`,
      );
    }
  } catch (e) {
    console.error(e.message);
    process.exitCode = 1;
  } finally {
    await pool?.end();
  }
}
