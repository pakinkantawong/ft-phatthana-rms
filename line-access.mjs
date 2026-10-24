// Access commands are parsed locally, never by a model. Only the configured owner can grant.
import {createHash,randomBytes,randomUUID} from 'node:crypto';
const hash=x=>createHash('sha256').update(x).digest('hex');
export function lineAccess({pool,ownerId}){
  const help='บัญชี LINE นี้ยังไม่ได้รับสิทธิ์ข้อมูลร้าน\nกรุณาส่ง “ขอสิทธิ์ ชื่อของคุณ” แล้วนำรหัสคำขอให้เจ้าของร้านตรวจและอนุมัติ';
  async function command(event,userId,text){
    const owner=userId===ownerId;
    const requested=/^ขอสิทธิ์\s+(.{1,60})$/u.exec(text);
    const grant=/^อนุมัติ\s+([a-f0-9]{8})\s+(พนักงาน|ผู้จัดการ)$/i.exec(text);
    const revoke=/^เพิกถอน\s+([a-f0-9]{8})$/i.exec(text);
    const list=text==='รายการขอสิทธิ์'||text==='รายชื่อผู้มีสิทธิ์';
    const looksLike=/^(?:ขอสิทธิ์|อนุมัติ|เพิกถอน|รายการขอสิทธิ์|รายชื่อผู้มีสิทธิ์)(?:\s|$)/u.test(text);
    if(!looksLike)return null;
    if(!owner&&(grant||revoke||list||/^(อนุมัติ|เพิกถอน)/u.test(text)))return 'เฉพาะเจ้าของร้านเท่านั้นที่อนุมัติหรือเพิกถอนสิทธิ์ได้';
    if(!requested&&!grant&&!revoke&&!list)return owner?
      'คำสั่งสิทธิ์\nรายการขอสิทธิ์\nรายชื่อผู้มีสิทธิ์\nอนุมัติ <รหัส> พนักงาน\nอนุมัติ <รหัส> ผู้จัดการ\nเพิกถอน <รหัส>':help;
    const c=await pool.connect();
    try{
      await c.query('BEGIN');
      const inserted=await c.query('INSERT INTO automation_line_controls(event_hash) VALUES($1) ON CONFLICT DO NOTHING',[hash(event)]);
      if(!inserted.rowCount){await c.query('COMMIT');return '';}
      let result;
      if(requested){
        if(owner)result='คุณเป็นเจ้าของร้านและมีสิทธิ์ครบอยู่แล้ว';
        else{
          const name=requested[1].replace(/[\r\n\x00-\x1f\x7f]/g,' ').trim();
          if(!name)result=help;
          else{
            const code=randomBytes(4).toString('hex').toUpperCase();
            const row=(await c.query(`INSERT INTO automation_line_members(id,code,user_hash,display_name)
              VALUES($1,$2,$3,$4) ON CONFLICT(user_hash) DO UPDATE SET
              display_name=CASE WHEN automation_line_members.status='approved' THEN automation_line_members.display_name ELSE EXCLUDED.display_name END,
              code=CASE WHEN automation_line_members.status='revoked' THEN EXCLUDED.code ELSE automation_line_members.code END,
              status=CASE WHEN automation_line_members.status='revoked' THEN 'pending' ELSE automation_line_members.status END,
              role=CASE WHEN automation_line_members.status='revoked' THEN NULL ELSE automation_line_members.role END
              RETURNING code,status`,[randomUUID(),code,hash(userId),name])).rows[0];
            result=row.status==='approved'?'บัญชีนี้ได้รับสิทธิ์แล้ว ลองถามสต็อกหรือข้อมูลตามสิทธิ์ของคุณได้เลย':
              `📝 รับคำขอสิทธิ์แล้ว\nชื่อที่แจ้ง: ${name}\nรหัสคำขอ: ${row.code}\nกรุณาแจ้งรหัสนี้กับเจ้าของร้านเพื่อยืนยันว่าเป็นคุณ ยังไม่เปิดข้อมูลร้าน`;
          }
        }
      }else if(list){
        const status=text==='รายการขอสิทธิ์'?'pending':'approved';
        const rows=(await c.query('SELECT code,display_name,role FROM automation_line_members WHERE status=$1 ORDER BY created_at LIMIT 21',[status])).rows;
        result=rows.length?[status==='pending'?'📝 รายการขอสิทธิ์ (ชื่อผู้ขอแจ้งเอง กรุณายืนยันตัวบุคคล)':'👥 ผู้มีสิทธิ์',
          ...rows.slice(0,20).map(r=>`${r.code} · ${r.display_name}${r.role?' · '+(r.role==='stock'?'พนักงาน: สต็อก':'ผู้จัดการ: ยอดขาย/กำไร/สต็อก/ร่างซื้อ'):''}`),
          ...(rows.length>20?['มีมากกว่า 20 รายการ กรุณาจัดการรายการแรกก่อน']:[]),
          'อนุมัติ <รหัส> พนักงาน / อนุมัติ <รหัส> ผู้จัดการ / เพิกถอน <รหัส>'].join('\n'):'ไม่มีรายการในกลุ่มนี้';
      }else if(grant){
        const role=grant[2]==='พนักงาน'?'stock':'manager';
        const row=(await c.query(`UPDATE automation_line_members SET role=$2,status='approved',decided_at=now()
          WHERE code=$1 AND status IN ('pending','approved') RETURNING display_name`,[grant[1].toUpperCase(),role])).rows[0];
        result=row?`✅ อนุมัติ ${row.display_name} เป็น${grant[2]}แล้ว\n${role==='stock'?'ดูได้เฉพาะสต็อก':'ดูยอดขาย กำไร สต็อก และร่างสั่งซื้อได้'}\nไม่มีสิทธิ์สั่งซื้อจริง แก้ข้อมูล หรืออนุมัติคนอื่น`:'ไม่พบคำขอที่อนุมัติได้ กรุณาตรวจรหัสจากรายการขอสิทธิ์';
      }else{
        const row=(await c.query("UPDATE automation_line_members SET status='revoked',role=NULL,decided_at=now() WHERE code=$1 RETURNING display_name",[revoke[1].toUpperCase()])).rows[0];
        result=row?`✅ เพิกถอนสิทธิ์ ${row.display_name} แล้ว`:'ไม่พบรหัสนี้';
      }
      await c.query('COMMIT');return result;
    }catch(e){await c.query('ROLLBACK');throw e;}finally{c.release();}
  }
  async function role(userId){
    if(userId===ownerId)return 'owner';
    return (await pool.query("SELECT role FROM automation_line_members WHERE user_hash=$1 AND status='approved'",[hash(userId)])).rows[0]?.role??null;
  }
  const once=async event=>(await pool.query('INSERT INTO automation_line_controls(event_hash) VALUES($1) ON CONFLICT DO NOTHING',[hash(event)])).rowCount===1;
  return {command,role,help,once,allows:(role,tool)=>role==='owner'||role==='manager'||(role==='stock'&&tool==='stock')};
}
