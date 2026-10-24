// Narrow, versioned tools for n8n and future read-only AI tools. No arbitrary SQL or writes
// to sales, stock or cash are exposed. Money is always integer satang.
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { rateLimit } from 'express-rate-limit';
import { z } from 'zod';
import {shopInsights} from './shop-insights.mjs';

export const tokenHash = token => createHash('sha256').update(token).digest('hex');
export async function issueAutomationToken(pool, name, scopes, days = 90) {
  if (!name || name.length > 80 || !Number.isInteger(days) || days < 1 || days > 365)
    throw Error('Invalid integration credential settings');
  if (!scopes.length || scopes.some(s => !['reports:read', 'stock:read', 'delivery:write'].includes(s)))
    throw Error('Invalid integration scope');
  const token = `ft_auto_${randomBytes(32).toString('hex')}`;
  const id = randomUUID();
  await pool.query(`INSERT INTO automation_tokens(id,name,token_hash,scopes,expires_at)
    VALUES($1,$2,$3,$4,now()+$5*interval '1 day')`, [id, name, tokenHash(token), scopes, days]);
  return { id, token };
}

export function mountAutomation({ app, pool, ApiError, clock, roundOf, closesAt, gateway }) {
  const base = '/integrations/v1';
  const date = z.iso.date();
  const latestClosed = () => new Date(Date.parse(`${roundOf()}T00:00:00Z`) - 86400000).toISOString().slice(0,10);
  app.use(base, rateLimit({ windowMs: 60000, limit: 60, standardHeaders: true, legacyHeaders: false }));
  app.use(base, async (req, res, next) => {
    res.set('Cache-Control', 'no-store');
    const match = /^Bearer (ft_auto_[a-f0-9]{64})$/.exec(req.headers.authorization ?? '');
    if (!match) throw new ApiError(401, 'Integration credential required');
    const row = (await pool.query(`SELECT id,scopes FROM automation_tokens
      WHERE token_hash=$1 AND revoked_at IS NULL AND expires_at>now()`, [tokenHash(match[1])])).rows[0];
    if (!row) throw new ApiError(401, 'Integration credential expired or revoked');
    req.integration = row;
    next();
  });
  const allow = scope => (req, res, next) => {
    if (!req.integration.scopes.includes(scope)) throw new ApiError(403, 'Integration scope denied');
    next();
  };
  const closedDate = value => {
    const d = date.parse(value ?? latestClosed());
    if (d >= roundOf()) throw new ApiError(409, 'The requested round is still open');
    return d;
  };
  async function report(d) {
    const c = await pool.connect();
    try {
      await c.query('BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY');
      const rows = (await c.query(`SELECT method,count(*)::int AS bills,sum(total)::text AS total_satang
        FROM sales WHERE status='active' AND coalesce(business_date,(created_at AT TIME ZONE 'Asia/Bangkok')::date)=$1
        GROUP BY method ORDER BY method`, [d])).rows;
      const last = (await c.query(`SELECT revision,confirmed_at FROM daily_closes WHERE business_date=$1 ORDER BY revision DESC LIMIT 1`,[d])).rows[0];
      await c.query('COMMIT');
      const methods = rows.map(r => ({ method:r.method, bills:r.bills, total_satang:Number(r.total_satang) }));
      return { contract_version:1, date:d, timezone:'Asia/Bangkok', currency:'THB', money_unit:'satang',
        generated_at:clock.now().toISOString(), closes_at:closesAt(d).toISOString(),
        status:!last?'AUTO_CLOSED':last.confirmed_at?'CONFIRMED':'COUNTED',
        revision:last?.revision ?? null, confirmed_at:last?.confirmed_at ?? null,
        gateway_simulated:gateway.simulated === true, gateway_test_mode:gateway.testMode === true,
        definition:'Active sales only; cancelled bills excluded; refunds are separate and not deducted.',
        bills:methods.reduce((n,r)=>n+r.bills,0), total_satang:methods.reduce((n,r)=>n+r.total_satang,0), methods };
    } catch(e) { await c.query('ROLLBACK'); throw e; } finally { c.release(); }
  }
  app.get(`${base}/reports/daily`, allow('reports:read'), async(req,res) => {
    res.json(await report(closedDate(req.query.date)));
  });
  async function stock(input={}) {
    const q = z.string().max(80).parse(input.q ?? '');
    const low = z.enum(['true','false']).parse(input.low ?? 'false') === 'true';
    const offset = z.coerce.number().int().min(0).max(1000000).parse(input.offset ?? 0);
    const rows = (await pool.query(`SELECT p.id,p.name,p.color,p.size,s.location,s.quantity,
      (SELECT v.name FROM product_models m JOIN suppliers v ON v.id=m.supplier_id WHERE m.id=p.model_id) AS supplier,
      (SELECT jsonb_object_agg(ss.location,jsonb_build_object('quantity',ss.quantity,'reserved',
        (SELECT coalesce(sum(rr.quantity),0)::int FROM stock_reservations rr WHERE rr.product_id=p.id AND rr.location=ss.location AND rr.status='HELD')))
        FROM stock ss WHERE ss.product_id=p.id) AS balances,
      CASE WHEN s.location='box' THEN p.box_threshold ELSE p.threshold END AS threshold,
      (SELECT coalesce(sum(r.quantity),0)::int FROM stock_reservations r WHERE r.product_id=p.id AND r.location=s.location AND r.status='HELD') AS reserved
      FROM products p JOIN stock s ON s.product_id=p.id WHERE p.deleted_at IS NULL
      AND ($1='' OR strpos(lower(p.id||' '||p.name),lower($1))>0)
      AND (NOT $2 OR s.quantity<=CASE WHEN s.location='box' THEN p.box_threshold ELSE p.threshold END)
      ORDER BY p.id,s.location LIMIT 101 OFFSET $3`,[q,low,offset])).rows;
    return {generated_at:clock.now().toISOString(),rows:rows.slice(0,100),next_offset:rows.length>100?offset+100:null};
  }
  app.get(`${base}/stock`, allow('stock:read'), async(req,res) => res.json(await stock(req.query)));
  const insights=shopInsights({pool,clock,roundOf,gateway,ApiError});
  app.get(`${base}/reports/weekly`,allow('reports:read'),async(req,res)=>res.json(await insights.weekly(req.query)));
  app.get(`${base}/reports/analysis`,allow('reports:read'),async(req,res)=>res.json(await insights.analysis(req.query)));
  app.get(`${base}/purchasing/draft`,allow('reports:read'),allow('stock:read'),async(req,res)=>res.json(await insights.purchaseDraft(req.query)));
  // A stable snapshot + LINE retry key survives workflow restarts and concurrent executions.
  // Re-send only with that key inside 23 hours (LINE retains retry keys for 24 hours).
  app.post(`${base}/deliveries/prepare`, allow('reports:read'), allow('delivery:write'), async(req,res)=>{
    const body = z.object({ date:date.optional(), destination:z.string().regex(/^U[a-f0-9]{32}$/) }).strict().parse(req.body);
    const d = closedDate(body.date), destination = tokenHash(body.destination);
    const payload = await report(d);
    await pool.query(`INSERT INTO automation_deliveries(id,business_date,destination,retry_key,payload)
      VALUES($1,$2,$3,$4,$5) ON CONFLICT(business_date,destination) DO NOTHING`,[randomUUID(),d,destination,randomUUID(),JSON.stringify(payload)]);
    const row = (await pool.query(`SELECT id,retry_key,payload,status,created_at FROM automation_deliveries
      WHERE business_date=$1 AND destination=$2`,[d,destination])).rows[0];
    const expired = clock.now().getTime() - new Date(row.created_at).getTime() >= 23*3600000;
    res.json({...row, should_send:row.status==='pending' && !expired, needs_attention:row.status==='pending' && expired});
  });
  app.post(`${base}/deliveries/:id/sent`, allow('delivery:write'), async(req,res)=>{
    const id = z.uuid().parse(req.params.id);
    const row = await pool.query(`UPDATE automation_deliveries SET status='sent',sent_at=coalesce(sent_at,now()) WHERE id=$1 RETURNING id`,[id]);
    if (!row.rowCount) throw new ApiError(404,'Delivery not found');
    res.json({ok:true});
  });
  return {readTool:async intent=>{
    if(intent.tool==='daily_report')return report(closedDate(intent.date??undefined));
    if(intent.tool==='stock')return stock({q:intent.query,low:String(intent.low)});
    if(intent.tool==='weekly_report')return insights.weekly(intent);
    if(intent.tool==='sales_analysis')return insights.analysis(intent);
    if(intent.tool==='purchase_draft')return insights.purchaseDraft(intent);
    throw new ApiError(400,'Unsupported read-only tool');
  }};
}
