// Bounded, read-only analytics. The model chooses parameters; SQL and arithmetic stay here.
import {z} from 'zod';
import {weekOf} from './weekly.mjs';

export const shiftDay=(day,n)=>new Date(Date.parse(day+'T00:00:00Z')+n*86400000).toISOString().slice(0,10);
const day=z.iso.date();
const literal=z.string().trim().max(80);
const numeric=row=>Object.fromEntries(Object.entries(row).map(([k,v])=>
  [k,typeof v==='string' && /^(?:total_satang|cost_satang|known_sales_satang|refund_satang|quantity|bills|reserved|sold|shelf|box|threshold|box_threshold|unit_cost)$/.test(k)?Number(v):v]));
export function shopInsights({pool,clock,roundOf,gateway,ApiError}){
  const latest=()=>shiftDay(roundOf(),-1);
  function range(input={}){
    const period=z.enum(['today','last_7_days','last_30_days','this_week','last_week','this_month','last_month','this_year','last_year','custom']).parse(input.period??'last_7_days');
    const end=latest(), current=new Date(clock.now().getTime()+7*3600000).toISOString().slice(0,10);let from,to=end;
    if(period==='last_7_days')from=shiftDay(end,-6);
    if(period==='last_30_days')from=shiftDay(end,-29);
    if(period==='this_week')from=weekOf(current);
    if(period==='last_week'){from=shiftDay(weekOf(current),-7);to=shiftDay(from,6);}
    if(period==='this_month')from=current.slice(0,7)+'-01';
    if(period==='last_month'){to=shiftDay(current.slice(0,7)+'-01',-1);from=to.slice(0,7)+'-01';}
    if(period==='this_year')from=current.slice(0,4)+'-01-01';
    if(period==='last_year'){from=(Number(current.slice(0,4))-1)+'-01-01';to=from.slice(0,4)+'-12-31';}
    if(period==='today'){from=new Date(clock.now().getTime()+7*3600000).toISOString().slice(0,10);to=from;}
    if(period==='custom'){from=day.parse(input.from);to=day.parse(input.to);}
    if(from>to)throw new ApiError(409,'ยังไม่มีรอบที่ปิดในช่วงวันที่ขอ');
    if(period!=='today'&&to>=roundOf())throw new ApiError(409,'ช่วงวันที่ขอมีรอบที่ยังไม่ปิด');
    if((Date.parse(to)-Date.parse(from))/86400000>365)throw new ApiError(400,'อ่านได้ไม่เกิน 366 วันต่อครั้ง');
    return {from,to,period};
  }
  const meta=()=>({contract_version:1,timezone:'Asia/Bangkok',currency:'THB',money_unit:'satang',generated_at:clock.now().toISOString(),
    gateway_simulated:gateway.simulated===true,gateway_test_mode:gateway.testMode===true,
    definition:'Active sales only. Cancelled bills excluded. Refunds shown separately, not deducted. Gross profit covers lines with known historical cost only.'});
  async function read(fn){
    const c=await pool.connect();
    try{await c.query('BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY');await c.query("SET LOCAL statement_timeout='10000ms'");
      const result=await fn(c);await c.query('COMMIT');return result;
    }catch(e){await c.query('ROLLBACK');throw e;}finally{c.release();}
  }
  const soldDay="coalesce(s.business_date,(s.created_at AT TIME ZONE 'Asia/Bangkok')::date)";
  // Company/name/cost are the snapshots on the bill, not today's mutable product catalog.
  async function figures(c,{from,to},query='',supplier=''){
    const args=[from,to,query,supplier];
    const lineFilter=`s.status='active' AND ${soldDay} BETWEEN $1 AND $2
      AND ($3='' OR strpos(lower(i.product_id||' '||i.name),lower($3))>0)
      AND ($4='' OR strpos(lower(coalesce(i.supplier,'')),lower($4))>0)`;
    const totals=numeric((await c.query(`SELECT count(DISTINCT s.id)::int AS bills,coalesce(sum(i.net),0)::text AS total_satang,
      coalesce(sum(i.quantity),0)::text AS quantity,coalesce(sum(i.unit_cost::bigint*i.quantity),0)::text AS cost_satang,
      coalesce(sum(i.net) FILTER(WHERE i.unit_cost IS NOT NULL),0)::text AS known_sales_satang
      FROM sale_items i JOIN sales s ON s.id=i.sale_id WHERE ${lineFilter}`,args)).rows[0]);
    const refunds=numeric((await c.query(`SELECT coalesce(sum(amount),0)::text AS refund_satang FROM refunds
      WHERE business_date BETWEEN $1 AND $2`,[from,to])).rows[0]);
    return {...totals,gross_known_satang:totals.known_sales_satang-totals.cost_satang,
      sales_without_cost_satang:totals.total_satang-totals.known_sales_satang,
      refund_satang:refunds.refund_satang,refund_scope:'Whole shop, by refund business date; not allocated to filtered products/companies'};
  }
  async function analysis(input={}){
    const period=range(input),query=literal.parse(input.q??input.query??''),supplier=literal.parse(input.supplier??'');
    const group=z.enum(['summary','day','month','product','supplier']).parse(input.group_by??'summary');
    const metric=z.enum(['sales','quantity','gross']).parse(input.metric??'sales');
    const limit=z.coerce.number().int().min(1).max(10).parse(input.limit??5);
    return read(async c=>{
      const totals=await figures(c,period,query,supplier);
      const size=(Date.parse(period.to)-Date.parse(period.from))/86400000+1;
      const previousPeriod={from:shiftDay(period.from,-size),to:shiftDay(period.from,-1)};
      const previous=await figures(c,previousPeriod,query,supplier);
      let rows=[];
      if(group!=='summary'){
        const keys={day:`${soldDay}::text`,month:`to_char(${soldDay},'YYYY-MM')`,product:'i.product_id',supplier:"coalesce(nullif(i.supplier,''),'ยังไม่ระบุบริษัท')"};
        const labels={day:keys.day,month:keys.month,product:"max(coalesce(nullif(i.supplier,'')||' · ','')||i.name||' · '||i.color||' · '||i.size)",supplier:keys.supplier};
        const sorts={sales:'sum(i.net)',quantity:'sum(i.quantity)',gross:'(coalesce(sum(i.net) FILTER(WHERE i.unit_cost IS NOT NULL),0)-coalesce(sum(i.unit_cost::bigint*i.quantity),0))'};
        rows=(await c.query(`SELECT ${keys[group]} AS id,${labels[group]} AS name,
          sum(i.net)::text AS total_satang,sum(i.quantity)::text AS quantity,count(DISTINCT s.id)::int AS bills,
          coalesce(sum(i.unit_cost::bigint*i.quantity),0)::text AS cost_satang,
          coalesce(sum(i.net) FILTER(WHERE i.unit_cost IS NOT NULL),0)::text AS known_sales_satang,
          (coalesce(sum(i.net) FILTER(WHERE i.unit_cost IS NOT NULL),0)-coalesce(sum(i.unit_cost::bigint*i.quantity),0)) AS gross_known_satang
          FROM sale_items i JOIN sales s ON s.id=i.sale_id WHERE s.status='active' AND ${soldDay} BETWEEN $1 AND $2
          AND ($3='' OR strpos(lower(i.product_id||' '||i.name),lower($3))>0)
          AND ($4='' OR strpos(lower(coalesce(i.supplier,'')),lower($4))>0)
          GROUP BY ${keys[group]} ${metric==='gross'?"HAVING count(i.unit_cost)>0":''}
          ORDER BY ${['day','month'].includes(group)?'id ASC':`${sorts[metric]} DESC,id ASC`} LIMIT $5`,
          [period.from,period.to,query,supplier,group==='day'?366:group==='month'?13:limit])).rows.map(r=>({...numeric(r),gross_known_satang:Number(r.gross_known_satang)}));
      }
      return {...meta(),...period,is_closed:period.to<roundOf(),group_by:group,metric,query,supplier,limit,totals,
        comparison:{...previousPeriod,total_satang:previous.total_satang,bills:previous.bills,
          difference_satang:totals.total_satang-previous.total_satang,
          percent:previous.total_satang===0?null:Math.round((totals.total_satang-previous.total_satang)*10000/previous.total_satang)/100},rows};
    });
  }
  async function weekly(input={}){
    const from=input.date?weekOf(day.parse(input.date)):shiftDay(weekOf(roundOf()),-7);
    const to=shiftDay(from,6);
    const data=await analysis({period:'custom',from,to,group_by:'product',metric:'sales',limit:5});
    return {...data,week_start:from,week_end:to,week_definition:'Sunday–Saturday'};
  }
  async function purchaseDraft(input={}){
    const supplier=literal.parse(input.supplier??''),query=literal.parse(input.q??input.query??'');
    const cover=z.coerce.number().int().min(1).max(30).parse(input.cover_days??14);
    const offset=z.coerce.number().int().min(0).max(1000000).parse(input.offset??0);
    const to=latest(),from=shiftDay(to,-27);
    return read(async c=>{
      const rows=(await c.query(`WITH history AS (
        SELECT i.product_id,sum(i.quantity)::bigint AS sold FROM sale_items i JOIN sales s ON s.id=i.sale_id
        WHERE s.status='active' AND ${soldDay} BETWEEN $1 AND $2 GROUP BY i.product_id
      ), reserved AS (
        SELECT product_id,location,sum(quantity)::bigint AS quantity FROM stock_reservations WHERE status='HELD' GROUP BY product_id,location
      ), tracked AS (
        SELECT DISTINCT product_id FROM movements
      ) SELECT p.id,p.name,p.color,p.size,p.unit_cost,p.threshold,p.box_threshold,
        v.id AS supplier_id,v.code AS supplier_code,v.name AS supplier,v.active AS supplier_active,
        b.quantity AS box,s.quantity AS shelf,coalesce(rb.quantity,0)+coalesce(rs.quantity,0) AS reserved,
        greatest(0,b.quantity-coalesce(rb.quantity,0))::int AS box_available,
        greatest(0,s.quantity-coalesce(rs.quantity,0))::int AS shelf_available,coalesce(h.sold,0) AS sold,
        t.product_id IS NOT NULL AS has_history
        FROM products p JOIN product_models m ON m.id=p.model_id LEFT JOIN suppliers v ON v.id=m.supplier_id
        JOIN stock b ON b.product_id=p.id AND b.location='box' JOIN stock s ON s.product_id=p.id AND s.location='shelf'
        LEFT JOIN reserved rb ON rb.product_id=p.id AND rb.location='box'
        LEFT JOIN reserved rs ON rs.product_id=p.id AND rs.location='shelf'
        LEFT JOIN history h ON h.product_id=p.id
        LEFT JOIN tracked t ON t.product_id=p.id
        WHERE p.deleted_at IS NULL AND ($3='' OR strpos(lower(coalesce(v.code,'')||' '||coalesce(v.name,'')),lower($3))>0)
        AND ($4='' OR strpos(lower(p.id||' '||p.name),lower($4))>0)
        ORDER BY v.code NULLS LAST,p.id`,[from,to,supplier,query])).rows.map(numeric);
      let excluded=0;const items=[];
      for(const r of rows){
        // Imported catalog zeroes are not evidence that goods need ordering before opening count.
        if(!r.has_history && r.box+r.shelf===0 && r.sold===0){excluded++;continue;}
        const available=r.box_available+r.shelf_available;
        const target=Math.max(r.threshold+r.box_threshold+2,Math.ceil(r.sold*cover/28));
        const buy=Math.max(0,target-available);
        const transfer=Math.min(r.box_available,Math.max(0,r.threshold+1-r.shelf_available));
        if(!buy&&!transfer)continue;
        items.push({...r,available,target,buy_quantity:buy,transfer_quantity:transfer,
          estimated_satang:r.unit_cost===null?null:r.unit_cost*buy,
          needs_supplier_review:!r.supplier_id||r.supplier_active!==true});
      }
      const groups=[];
      for(const r of items.slice(offset,offset+100)){
        let group=groups.find(g=>g.supplier_id===r.supplier_id);
        if(!group){group={supplier_id:r.supplier_id,supplier_code:r.supplier_code,supplier:r.supplier??'ยังไม่ระบุบริษัท',items:[]};groups.push(group);}
        group.items.push(r);
      }
      return {...meta(),draft:true,read_only:true,from,to,cover_days:cover,history_days:28,supplier,query,
        formula:'target=max(shelf threshold+box threshold+2,ceil(active units sold in 28 closed rounds*cover days/28)); buy=max(0,target-total unreserved stock)',
        warning:'Draft only. Check opening count, existing orders, demand, supplier and quoted price before ordering. Transfers are suggestions only. No order sent or stock changed.',
        excluded_unverified_zero_products:excluded,total_items:items.length,
        total_buy_quantity:items.reduce((n,r)=>n+r.buy_quantity,0),
        known_estimated_satang:items.reduce((n,r)=>n+(r.estimated_satang??0),0),
        unpriced_items:items.filter(r=>r.buy_quantity>0&&r.unit_cost===null).length,
        groups,next_offset:offset+100<items.length?offset+100:null};
    });
  }
  return {analysis,weekly,purchaseDraft,range};
}
