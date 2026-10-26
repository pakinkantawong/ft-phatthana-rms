import {randomUUID} from 'node:crypto';
import {z} from 'zod';

export async function transferTotals(c,from,to) {
  return (await c.query(`SELECT count(*)::integer AS count,coalesce(sum(gross),0)::bigint::text AS gross,
    coalesce(sum(fee),0)::bigint::text AS fee,coalesce(sum(deposited),0)::bigint::text AS deposited,
    coalesce(sum(gross::bigint-fee-deposited),0)::text AS difference
    FROM omise_transfers WHERE cancelled_at IS NULL AND transferred_on BETWEEN $1 AND $2`,[from,to])).rows[0];
}
export function mountOmiseTransfers({app,pool,manager,mutate,ApiError}) {
  const money=z.number().int().min(0).max(1000000000);
  const fields=z.object({transferred_on:z.iso.date(),reference_no:z.string().trim().min(1).max(100),
    gross:money.positive(),fee:money,deposited:money,note:z.string().trim().max(300).default(''),evidence_id:z.uuid()}).strict();
  const audit=(c,req,action,id,details)=>c.query('INSERT INTO audit_logs(actor,action,reference,details) VALUES($1,$2,$3,$4)',[req.user.id,action,id,JSON.stringify(details)]);
  app.get('/api/omise-transfers',manager,async(req,res)=>{
    const rows=(await pool.query(`SELECT t.*,t.transferred_on::text AS transferred_on,
      (t.gross::bigint-t.fee-t.deposited)::text AS difference,u.name AS actor_name
      FROM omise_transfers t JOIN users u ON u.id=t.actor ORDER BY t.transferred_on DESC,t.created_at DESC LIMIT 200`)).rows;
    res.json({rows});
  });
  app.post('/api/omise-transfers',manager,async(req,res)=>{
    const b=fields.parse(req.body);
    if(b.fee>b.gross)throw new ApiError(400,'ค่าธรรมเนียมต้องไม่เกินยอดก่อนหัก');
    if(b.gross-b.fee!==b.deposited&&!b.note)throw new ApiError(400,'ระบุเหตุผลของยอดที่ต่างจากยอดก่อนหักลบค่าธรรมเนียม');
    const id=randomUUID();
    res.status(201).json(await mutate(req,async c=>{
      if(!(await c.query('SELECT 1 FROM evidence_files WHERE id=$1',[b.evidence_id])).rowCount)throw new ApiError(404,'ไม่พบไฟล์หลักฐาน');
      const row=(await c.query(`INSERT INTO omise_transfers(id,transferred_on,reference_no,gross,fee,deposited,note,evidence_id,actor)
        VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9) RETURNING *`,[id,b.transferred_on,b.reference_no,b.gross,b.fee,b.deposited,b.note,b.evidence_id,req.user.id])).rows[0];
      await audit(c,req,'omise_transfer.recorded',id,{reference_no:b.reference_no,transferred_on:b.transferred_on,gross:b.gross,fee:b.fee,deposited:b.deposited});return row;
    }));
  });
  app.post('/api/omise-transfers/:id/cancel',manager,async(req,res)=>{
    const id=z.uuid().parse(req.params.id),b=z.object({reason:z.string().trim().min(1).max(300)}).strict().parse(req.body);
    res.status(201).json(await mutate(req,async c=>{
      const row=(await c.query('SELECT * FROM omise_transfers WHERE id=$1 FOR UPDATE',[id])).rows[0];
      if(!row)throw new ApiError(404,'ไม่พบยอดโอน');if(row.cancelled_at)throw new ApiError(409,'ยกเลิกยอดโอนนี้แล้ว');
      await c.query('UPDATE omise_transfers SET cancelled_at=now(),cancelled_by=$2,cancel_reason=$3 WHERE id=$1',[id,req.user.id,b.reason]);
      await audit(c,req,'omise_transfer.cancelled',id,b);return {ok:true};
    }));
  });
}
