// Read-only shop tools and deterministic response formatting shared by Gemini.


export const schema = {type:'object',additionalProperties:false,required:['tool','date','query','low'],properties:{
  tool:{type:'string',enum:['daily_report','stock','weekly_report','sales_analysis','purchase_draft','unsupported']},
  date:{type:['string','null']},query:{type:'string',maxLength:80},low:{type:'boolean'},
  period:{type:'string',enum:['last_7_days','last_30_days','this_week','last_week','this_month','last_month','custom']},
  from:{type:'string'},to:{type:'string'},
  group_by:{type:'string',enum:['summary','day','product','supplier']},metric:{type:'string',enum:['sales','quantity','gross']},
  supplier:{type:'string',maxLength:80},limit:{type:'integer',minimum:1,maximum:10},cover_days:{type:'integer',minimum:1,maximum:30}
}};
const validDay=d=>typeof d==='string' && /^\d{4}-\d{2}-\d{2}$/.test(d) && Number.isFinite(Date.parse(d+'T00:00:00Z')) && new Date(d+'T00:00:00Z').toISOString().slice(0,10)===d;
export function validateIntent(x) {
  if(!x || Object.keys(x).some(k=>!Object.hasOwn(schema.properties,k)) ||
    !schema.properties.tool.enum.includes(x.tool) || typeof x.low!=='boolean' ||
    typeof x.query!=='string' || x.query.length>80 || !(x.date===null || validDay(x.date)))
    throw Error('Invalid AI tool selection');
  for(const field of ['period','group_by','metric'])if(x[field]!==undefined&&!schema.properties[field].enum.includes(x[field]))throw Error('Invalid AI tool selection');
  for(const field of ['from','to'])if(x[field]!==undefined&&!validDay(x[field]))throw Error('Invalid AI tool selection');
  if(x.period==='custom'&&(!validDay(x.from)||!validDay(x.to)))throw Error('Invalid AI tool selection');
  if(x.supplier!==undefined&&(typeof x.supplier!=='string'||x.supplier.length>80))throw Error('Invalid AI tool selection');
  for(const field of ['limit','cover_days'])if(x[field]!==undefined&&(!Number.isInteger(x[field])||x[field]<1||x[field]>schema.properties[field].maximum))throw Error('Invalid AI tool selection');
  return x;
}
export function normalizeIntent(x) {
  validateIntent(x);
  // Filter labels are not product names: do not search literally for "low stock".
  if(x.tool==='stock' && x.low && /^(low[ -]?stock|สินค้า(?:อะไร)?ใกล้หมด|ของใกล้หมด|ใกล้หมด|ทั้งหมด|all)$/i.test(x.query.trim()))
    return {...x,query:''};
  return x;
}
export function formatResult(intent,d) {
  const money=n=>(n/100).toLocaleString('th-TH',{minimumFractionDigits:2,maximumFractionDigits:2});
  const checkedMoney=n=>{if(!Number.isSafeInteger(n))throw Error('Invalid report amount');return money(n);};
  const warning=()=>d.gateway_simulated?'⚠️ ร้านยังใช้ตัวจำลองชำระเงิน':d.gateway_test_mode?'⚠️ Payment Gateway โหมดทดสอบ':null;
  if(['weekly_report','sales_analysis'].includes(intent.tool)){
    if(d.money_unit!=='satang'||!d.totals||!Array.isArray(d.rows))throw Error('Invalid analysis data');
    const t=d.totals,lines=[intent.tool==='weekly_report'?'สรุปยอดขายรายสัปดาห์ (อาทิตย์–เสาร์)':'วิเคราะห์ยอดขาย',`${d.from} ถึง ${d.to} · เฉพาะรอบปิดแล้ว`];
    if(warning())lines.unshift(warning());
    if(d.query||d.supplier)lines.push(`กรอง: ${[d.supplier,d.query].filter(Boolean).join(' · ')}`);
    lines.push(`ยอดขาย ${checkedMoney(t.total_satang)} บาท / ${t.bills} บิล / ${t.quantity} ชิ้น`,
      `กำไรขั้นต้นเฉพาะที่ทราบต้นทุน ${checkedMoney(t.gross_known_satang)} บาท`,
      `ยอดขายที่ยังไม่มีต้นทุน ${checkedMoney(t.sales_without_cost_satang)} บาท`,
      `เงินคืนทั้งร้าน ${checkedMoney(t.refund_satang)} บาท (แยกตามวันคืน ไม่หักยอดขายด้านบน)`);
    const c=d.comparison;
    if(c)lines.push(`เทียบ ${c.from}–${c.to}: ${c.difference_satang>=0?'+':''}${checkedMoney(c.difference_satang)} บาท`+
      (c.percent===null?' (ฐานเดิมเป็น 0 จึงไม่คำนวณ %)':` (${c.percent>=0?'+':''}${c.percent}%)`));
    const metric=d.metric??'sales';
    if(metric==='gross'&&t.sales_without_cost_satang>0)lines.push('ต้นทุนยังไม่ครบ จัดอันดับได้เฉพาะกำไรส่วนที่ทราบ ไม่ใช่กำไรทั้งหมด');
    if(d.rows.length)lines.push(d.group_by==='day'?'ยอดรายวัน':`อันดับตาม${metric==='quantity'?'จำนวนชิ้น':metric==='gross'?'กำไรเฉพาะที่ทราบต้นทุน':'ยอดขาย'}`);
    for(const r of d.rows.slice(0,10))lines.push(`${String(r.name).slice(0,110)}: ${checkedMoney(r.total_satang)} บาท / ${r.quantity} ชิ้น`+
      (metric==='gross'?` / กำไรที่ทราบ ${checkedMoney(r.gross_known_satang)} บาท`+(r.known_sales_satang<r.total_satang?' (ต้นทุนไม่ครบ)':''):''));
    if(d.rows.length>10)lines.push('แสดง 10 วันแรก กรุณาระบุช่วงวันที่ให้แคบลงเพื่อดูต่อ');
    if(!t.bills)lines.push('ไม่พบยอดขายในช่วง/เงื่อนไขนี้ ไม่ได้หมายความว่ามีข้อมูลครบทุกวัน');
    lines.push('ยอดบิลใช้งาน ไม่รวมบิลยกเลิก; ไม่ใช่ยอดส่งมอบเงินประจำสัปดาห์',`ข้อมูล ณ ${d.generated_at}`);
    return lines.join('\n').slice(0,4500);
  }
  if(intent.tool==='purchase_draft'){
    if(!d.draft||!Array.isArray(d.groups)||d.money_unit!=='satang')throw Error('Invalid purchase draft');
    const lines=['ร่างรายการสั่งซื้อ — ยังไม่ได้สั่งหรือแก้สต็อก',`ยอดขายย้อนหลัง ${d.from}–${d.to} / เตรียมของ ${d.cover_days} วัน`,
      'เป้า = มากกว่าจุดเตือนเชลฟ์+กล่อง หรือยอดขายเฉลี่ยคูณวันเตรียมของ ใช้ค่าที่สูงกว่า',
      'หักของกันจองแล้ว; เติมเชลฟ์จากกล่องก่อน',
      `รวมเสนอซื้อ ${d.total_buy_quantity} ชิ้น / ${d.total_items} รายการที่ต้องตรวจ`,
      `ประมาณการเฉพาะที่มีราคาซื้อล่าสุด ${checkedMoney(d.known_estimated_satang)} บาท (ไม่ใช่ใบเสนอราคา)`,
      `ยังไม่มีราคาซื้อ ${d.unpriced_items} รายการ`];
    if(warning())lines.unshift(warning());
    let shown=0;
    for(const g of d.groups){
      if(shown>=10)break;
      lines.push(`บริษัท ${g.supplier_code??''} ${g.supplier}`.trim());
      for(const r of g.items){
        if(shown++>=10)break;
        lines.push(`${r.id} · ${String(r.name).slice(0,55)} ${r.color} ${r.size}: เหลือขายได้ ${r.available}, เป้า ${r.target}, ซื้อ ${r.buy_quantity}, ย้ายกล่อง→เชลฟ์ ${r.transfer_quantity}`+
          (r.needs_supplier_review?' ⚠️ ตรวจบริษัท/สถานะก่อนสั่ง':''));
      }
    }
    if(d.total_items>10||d.next_offset!==null)lines.push('แสดงไม่เกิน 10 รายการ กรุณาระบุชื่อบริษัทหรือสินค้าเพื่อดูรายละเอียด');
    if(!d.total_items)lines.push('ไม่พบรายการที่เสนอเติม/ซื้อภายใต้เงื่อนไขนี้');
    if(d.excluded_unverified_zero_products)lines.push(`เว้น ${d.excluded_unverified_zero_products} สินค้ายอด 0 ที่ยังไม่มีประวัติ ต้องตรวจนับก่อน`);
    lines.push('ผู้จัดการตรวจยอดนับจริง คำสั่งซื้อเดิม และราคากับบริษัทก่อนสั่ง',`ข้อมูล ณ ${d.generated_at}`);
    return lines.join('\n').slice(0,4500);
  }
  if(intent.tool==='daily_report'){
    if(d.money_unit!=='satang'||!Number.isSafeInteger(d.total_satang)||!Number.isInteger(d.bills)||!Array.isArray(d.methods))throw Error('Invalid report data');
    const statuses={AUTO_CLOSED:'ปิดรอบแล้ว รอนับเงิน',COUNTED:'นับเงินแล้ว รอผู้จัดการยืนยัน',CONFIRMED:'ผู้จัดการยืนยันแล้ว'};
    if(!statuses[d.status])throw Error('Unknown round status');
    const lines=[`ยอดขายรอบ ${d.date}`,`รวม ${money(d.total_satang)} บาท / ${d.bills} บิล`];
    for(const m of d.methods){if(!Number.isSafeInteger(m.total_satang))throw Error('Invalid method amount');lines.push(`${m.method}: ${money(m.total_satang)} บาท`);}
    lines.push(statuses[d.status],'ยอดบิลใช้งาน ไม่รวมบิลยกเลิก; เงินคืนแยกต่างหาก',`ข้อมูล ณ ${d.generated_at}`);
    if(d.gateway_simulated)lines.unshift('⚠️ ร้านยังใช้ตัวจำลองชำระเงิน');
    else if(d.gateway_test_mode)lines.unshift('⚠️ Payment Gateway โหมดทดสอบ');
    return lines.join('\n');
  }
  if(!Array.isArray(d.rows))throw Error('Invalid stock data');
  const lines=[intent.low?'สินค้าใกล้หมด (แยกเชลฟ์/กล่อง)':'ผลค้นหาสต็อกสินค้า'];
  for(const r of d.rows.slice(0,10)){
    if(!Number.isInteger(r.quantity)||!Number.isInteger(r.reserved))throw Error('Invalid stock quantity');
    lines.push(`${r.id} · ${String(r.name).slice(0,80)} · ${r.location==='shelf'?'เชลฟ์':'กล่อง'}: ${r.quantity} ชิ้น (กันไว้ ${r.reserved})`);
  }
  if(!d.rows.length)lines.push('ไม่พบสินค้าตามเงื่อนไข');
  if(d.rows.length>10||d.next_offset!==null)lines.push('แสดงไม่เกิน 10 รายการ กรุณาระบุชื่อหรือรหัสสินค้าให้แคบลง');
  lines.push(`ข้อมูล ณ ${d.generated_at}`);
  return lines.join('\n').slice(0,4500);
}
