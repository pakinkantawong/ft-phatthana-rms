// Read-only Omise API -> local reporting snapshots. Never creates or sends a transfer.
export function createFinanceSync({pool,gateway,broadcast=()=>{},now=()=>new Date(),intervalMs=300000,pageBudget=5,onError=()=>{}}) {
  const enabled=gateway?.provider==='OMISE'&&!gateway.simulated&&!!gateway.finance;
  const live=enabled&&!gateway.testMode;
  let inflight=null,timer=null,controller=null,stopped=false;
  async function saveTransfer(c,t) {
    const changed=(await c.query(`INSERT INTO omise_finance_transfers(provider_ref,livemode,status,provider_created_at,paid_at,gross,fee,fee_vat,deposited,recipient_ref,bank_brand)
      VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)
      ON CONFLICT(provider_ref,livemode) DO UPDATE SET status=excluded.status,paid_at=excluded.paid_at,gross=excluded.gross,fee=excluded.fee,fee_vat=excluded.fee_vat,deposited=excluded.deposited,bank_brand=excluded.bank_brand,last_checked_at=now()
      WHERE (omise_finance_transfers.status<>'PAID' OR excluded.status='PAID') AND
      (omise_finance_transfers.status,omise_finance_transfers.paid_at,omise_finance_transfers.gross,omise_finance_transfers.fee,omise_finance_transfers.fee_vat,omise_finance_transfers.deposited,omise_finance_transfers.bank_brand)
      IS DISTINCT FROM (excluded.status,excluded.paid_at,excluded.gross,excluded.fee,excluded.fee_vat,excluded.deposited,excluded.bank_brand) RETURNING provider_ref`,
      [t.id,live,t.status,t.created_at,t.paid_at,t.gross,t.fee,t.fee_vat,t.deposited,t.recipient,t.bank])).rowCount;
    await c.query('UPDATE omise_finance_transfers SET last_checked_at=now() WHERE provider_ref=$1 AND livemode=$2',[t.id,live]);
    if(changed)await c.query(`INSERT INTO audit_logs(actor_type,source_event,action,reference,details) VALUES('GATEWAY',$1,'omise.transfer_synced',$1,$2)`,
      [t.id,JSON.stringify({status:t.status,gross:t.gross,fee:t.fee+t.fee_vat,deposited:t.deposited})]);
    return changed;
  }
  async function execute(signal) {
    const c=await pool.connect();let locked=false,changed=0;
    try {
      locked=(await c.query("SELECT pg_try_advisory_lock(hashtextextended($1,0)) AS held",['ft-omise-finance-'+live])).rows[0].held;
      if(!locked)return {skipped:'busy'};
      await c.query('INSERT INTO omise_finance_sync(livemode) VALUES($1) ON CONFLICT DO NOTHING',[live]);
      await c.query('UPDATE omise_finance_sync SET last_attempt_at=now() WHERE livemode=$1',[live]);
      let state=(await c.query('SELECT * FROM omise_finance_sync WHERE livemode=$1',[live])).rows[0];
      if(!state.to_at) {
        await c.query('UPDATE omise_finance_sync SET to_at=$2,page_offset=0,expected_total=NULL WHERE livemode=$1',[live,now()]);
        state=(await c.query('SELECT * FROM omise_finance_sync WHERE livemode=$1',[live])).rows[0];
      }
      let complete=false;
      for(let page=0;page<pageBudget;page++) {
        signal.throwIfAborted();
        const batch=await gateway.finance.listTransfers({from:state.from_at.toISOString(),to:state.to_at.toISOString(),offset:state.page_offset,signal});
        if(state.expected_total!=null&&state.expected_total!==batch.total) {
          await c.query('UPDATE omise_finance_sync SET page_offset=0,expected_total=$2 WHERE livemode=$1',[live,batch.total]);
          state.page_offset=0;state.expected_total=batch.total;continue;
        }
        if(state.expected_total==null){state.expected_total=batch.total;await c.query('UPDATE omise_finance_sync SET expected_total=$2 WHERE livemode=$1',[live,batch.total]);}
        if(!batch.scanned&&state.page_offset<batch.total)throw Error('No pagination progress');
        const offset=state.page_offset+batch.scanned;
        complete=offset>=batch.total;
        await c.query('BEGIN');
        for(const t of batch.rows)changed+=await saveTransfer(c,t);
        await c.query('UPDATE omise_finance_sync SET page_offset=$2 WHERE livemode=$1',[live,offset]);
        await c.query('COMMIT');state.page_offset=offset;
        if(complete)break;
      }
      // Poll old pending transfers as well as newly created ones. Rotate by last check.
      const pending=(await c.query("SELECT provider_ref FROM omise_finance_transfers WHERE livemode=$1 AND status NOT IN ('PAID','CANCELLED') ORDER BY last_checked_at LIMIT 100",[live])).rows;
      for(const row of pending) {
        signal.throwIfAborted();
        try {
          const t=await gateway.finance.transfer({id:row.provider_ref,signal});
          if(t){await c.query('BEGIN');changed+=await saveTransfer(c,t);await c.query('COMMIT');}
          else await c.query('UPDATE omise_finance_transfers SET last_checked_at=now() WHERE provider_ref=$1 AND livemode=$2',[row.provider_ref,live]);
        } catch(e) {await c.query('ROLLBACK');await c.query('UPDATE omise_finance_transfers SET last_checked_at=now() WHERE provider_ref=$1 AND livemode=$2',[row.provider_ref,live]);throw e;}
      }
      // Only charge IDs already verified by this shop's payment flow are eligible.
      const charges=(await c.query(`SELECT g.id,g.provider_ref,g.internal_ref,g.amount,f.verified_at,f.amount AS old_amount,f.fee AS old_fee,f.fee_vat AS old_vat,f.net AS old_net FROM gateway_payments g
        LEFT JOIN omise_charge_fees f ON f.gateway_payment_id=g.id AND f.livemode=$1
        WHERE g.provider='OMISE' AND g.status='SUCCEEDED' AND g.provider_ref IS NOT NULL
        AND (($1 AND g.provider_ref NOT LIKE 'chrg_test_%') OR (NOT $1 AND g.provider_ref LIKE 'chrg_test_%'))
        AND (f.verified_at IS NULL OR (f.last_checked_at<now()-interval '1 day' AND g.paid_at>now()-interval '7 days'))
        ORDER BY coalesce(f.last_checked_at,'1970-01-01'::timestamptz),g.created_at LIMIT 100`,[live])).rows;
      for(const g of charges) {
        signal.throwIfAborted();
        await c.query(`INSERT INTO omise_charge_fees(provider_ref,livemode,gateway_payment_id) VALUES($1,$2,$3)
          ON CONFLICT(provider_ref,livemode) DO UPDATE SET last_checked_at=now()`,[g.provider_ref,live,g.id]);
        const fee=await gateway.finance.charge({providerRef:g.provider_ref,internalRef:g.internal_ref,amount:g.amount,signal});
        await c.query('BEGIN');
        await c.query(`UPDATE omise_charge_fees SET amount=$3,fee=$4,fee_vat=$5,net=$6,paid_at=$7,verified_at=now(),last_checked_at=now()
          WHERE provider_ref=$1 AND livemode=$2`,[g.provider_ref,live,fee.amount,fee.fee,fee.fee_vat,fee.net,fee.paid_at]);
        if(!g.verified_at||Number(g.old_amount)!==fee.amount||Number(g.old_fee)!==fee.fee||Number(g.old_vat)!==fee.fee_vat||Number(g.old_net)!==fee.net){
          await c.query("INSERT INTO audit_logs(actor_type,source_event,action,reference,details) VALUES('GATEWAY',$1,'omise.fees_synced',$1,$2)",[g.provider_ref,JSON.stringify({amount:fee.amount,fee:fee.fee+fee.fee_vat,net:fee.net})]);changed++;
        }
        await c.query('COMMIT');
      }
      if(complete) {
        // Overlap the creation-time window; old pending items are handled independently above.
        const from=new Date(Math.max(0,state.to_at.getTime()-86400000));
        await c.query('UPDATE omise_finance_sync SET from_at=$2,to_at=NULL,page_offset=0,expected_total=NULL,last_success_at=now(),last_error=NULL WHERE livemode=$1',[live,from]);
      } else await c.query('UPDATE omise_finance_sync SET last_error=NULL WHERE livemode=$1',[live]);
      if(changed)broadcast();
      return {complete,changed};
    }catch(e) {
      onError(e);
      await c.query('ROLLBACK').catch(()=>{});
      if(locked&&!stopped)await c.query("UPDATE omise_finance_sync SET last_error='ดึงข้อมูล Omise ไม่สำเร็จ ระบบจะตรวจซ้ำอัตโนมัติ' WHERE livemode=$1",[live]).catch(()=>{});
      return {error:true};
    }finally {
      if(locked)await c.query('SELECT pg_advisory_unlock(hashtextextended($1,0))',['ft-omise-finance-'+live]).catch(()=>{});
      c.release();
    }
  }
  function run() {
    if(!enabled||stopped)return Promise.resolve({skipped:'disabled'});
    if(inflight)return inflight;
    controller=new AbortController();
    const deadline=setTimeout(()=>controller.abort(),90000);deadline.unref();
    inflight=execute(controller.signal).catch(()=>({error:true})).finally(()=>{clearTimeout(deadline);controller=null;inflight=null;});
    return inflight;
  }
  return {enabled,live,run,
    start(){if(!enabled||timer)return;stopped=false;void run();timer=setInterval(()=>{void run();},intervalMs);timer.unref();},
    async stop(){stopped=true;clearInterval(timer);timer=null;controller?.abort();await inflight;},
  };
}

export async function transferTotals(c,from,to,{enabled=false,live=false}={}) {
  if(!enabled)return {count:0,gross:'0',fee:'0',deposited:'0',charge_fees:{count:0,gross:'0',fee:'0',net:'0'},waiting_fees:0,sync:{enabled:false,mode:'SIMULATOR'}};
  const transfer=(await c.query(`SELECT count(*)::integer AS count,coalesce(sum(gross),0)::text AS gross,
    coalesce(sum(fee+fee_vat),0)::text AS fee,coalesce(sum(deposited),0)::text AS deposited
    FROM omise_finance_transfers WHERE livemode=$3 AND status='PAID' AND (paid_at AT TIME ZONE 'Asia/Bangkok')::date BETWEEN $1 AND $2`,[from,to,live])).rows[0];
  const fees=(await c.query(`SELECT count(*)::integer AS count,coalesce(sum(amount),0)::text AS gross,
    coalesce(sum(fee+fee_vat),0)::text AS fee,coalesce(sum(net),0)::text AS net FROM omise_charge_fees
    WHERE livemode=$3 AND verified_at IS NOT NULL AND (paid_at AT TIME ZONE 'Asia/Bangkok')::date BETWEEN $1 AND $2`,[from,to,live])).rows[0];
  const sync=(await c.query('SELECT last_attempt_at,last_success_at,last_error,to_at IS NOT NULL AS backfilling FROM omise_finance_sync WHERE livemode=$1',[live])).rows[0]??{};
  const pending=(await c.query(`SELECT count(*)::int AS n FROM gateway_payments g LEFT JOIN omise_charge_fees f ON f.gateway_payment_id=g.id AND f.livemode=$3
    WHERE g.provider='OMISE' AND g.status='SUCCEEDED' AND (($3 AND g.provider_ref NOT LIKE 'chrg_test_%') OR (NOT $3 AND g.provider_ref LIKE 'chrg_test_%')) AND f.verified_at IS NULL AND (g.paid_at AT TIME ZONE 'Asia/Bangkok')::date BETWEEN $1 AND $2`,[from,to,live])).rows[0].n;
  const statuses=(await c.query("SELECT count(*) FILTER(WHERE status IN ('PENDING','PROCESSING'))::int AS pending,count(*) FILTER(WHERE status='FAILED')::int AS failed FROM omise_finance_transfers WHERE livemode=$1",[live])).rows[0];
  return {...transfer,charge_fees:fees,waiting_fees:pending,pending_transfers:statuses.pending,failed_transfers:statuses.failed,sync:{enabled,mode:enabled?(live?'LIVE':'TEST'):'SIMULATOR',...sync}};
}
