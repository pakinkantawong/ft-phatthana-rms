// Read-only shop tools and deterministic response formatting shared by Gemini.


export const schema = {type:'object',additionalProperties:false,required:['tool','date','query','low'],properties:{
  tool:{type:'string',enum:['daily_report','stock','weekly_report','sales_analysis','purchase_draft','unsupported']},
  date:{type:['string','null']},query:{type:'string',maxLength:80},low:{type:'boolean'},
  period:{type:'string',enum:['today','last_7_days','last_30_days','this_week','last_week','this_month','last_month','this_year','last_year','custom']},
  from:{type:'string'},to:{type:'string'},
  group_by:{type:'string',enum:['summary','day','month','product','supplier']},metric:{type:'string',enum:['sales','quantity','gross']},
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
export function thaiDate(value){
  if(!validDay(value))return String(value??'');
  return new Intl.DateTimeFormat('th-TH',{day:'numeric',month:'short',year:'numeric',timeZone:'UTC'}).format(new Date(value+'T00:00:00Z'));
}
const thaiStamp=value=>{
  const at=new Date(value);
  if(!Number.isFinite(at.getTime()))return String(value??'');
  return new Intl.DateTimeFormat('th-TH',{day:'numeric',month:'short',year:'numeric',hour:'2-digit',minute:'2-digit',hourCycle:'h23',timeZone:'Asia/Bangkok'}).format(at)+' น.';
};
export function formatResult(intent,d) {
  const money=n=>(n/100).toLocaleString('th-TH',{minimumFractionDigits:2,maximumFractionDigits:2});
  const checkedMoney=n=>{if(!Number.isSafeInteger(n))throw Error('Invalid report amount');return money(n);};
  const warning=()=>d.gateway_simulated?'⚠️ ข้อมูลจากระบบชำระเงินจำลอง':d.gateway_test_mode?'⚠️ ระบบชำระเงินอยู่ในโหมดทดสอบ':null;
  const footer=lines=>{if(warning())lines.push(warning());lines.push(`อัปเดต ${thaiStamp(d.generated_at)}`);return lines.join('\n').slice(0,4500);};
  if(['weekly_report','sales_analysis'].includes(intent.tool)){
    if(d.money_unit!=='satang'||!d.totals||!Array.isArray(d.rows))throw Error('Invalid analysis data');
    const t=d.totals,title=intent.tool==='weekly_report'?'📊 สรุปยอดขายรายสัปดาห์ (อาทิตย์–เสาร์)':d.period==='today'?'📊 สรุปยอดขายวันนี้':d.period?.endsWith('_year')?'📊 สรุปยอดขายรายปี':d.period?.endsWith('_month')?'📊 สรุปยอดขายรายเดือน':'📊 วิเคราะห์ยอดขาย';
    const lines=[title,'F.T. พัฒนา',`${thaiDate(d.from)} – ${thaiDate(d.to)}`,
      d.is_closed===false?'🕒 ยอดระหว่างวัน ยังไม่ปิดรอบ':'เฉพาะรอบที่ปิดแล้ว',''];
    if(d.query||d.supplier)lines.push(`กรอง: ${[d.supplier,d.query].filter(Boolean).join(' · ')}`);
    lines.push(`💰 ยอดขาย ${checkedMoney(t.total_satang)} บาท`,`🧾 จำนวน ${t.bills} บิล · ${t.quantity} ชิ้น`,'',
      `กำไรขั้นต้นที่ทราบต้นทุน ${checkedMoney(t.gross_known_satang)} บาท`);
    if(t.sales_without_cost_satang>0)lines.push(`⚠️ ยอดขายที่ยังไม่มีต้นทุน ${checkedMoney(t.sales_without_cost_satang)} บาท`);
    lines.push(`เงินคืนทั้งร้าน ${checkedMoney(t.refund_satang)} บาท (แยกตามวันคืน ไม่หักยอดขาย)`);
    const c=d.comparison;
    if(c&&d.is_closed!==false)lines.push('',`📈 เทียบ ${thaiDate(c.from)} – ${thaiDate(c.to)}`,`${c.difference_satang>=0?'+':''}${checkedMoney(c.difference_satang)} บาท`+
      (c.percent===null?' (ฐานเดิมเป็น 0 จึงไม่คำนวณ %)':` (${c.percent>=0?'+':''}${c.percent}%)`));
    const metric=d.metric??'sales';
    if(metric==='gross'&&t.sales_without_cost_satang>0)lines.push('ต้นทุนยังไม่ครบ จัดอันดับได้เฉพาะกำไรส่วนที่ทราบ ไม่ใช่กำไรทั้งหมด');
    const shown=d.group_by==='month'?12:10;
    if(d.rows.length)lines.push('',d.group_by==='day'?'📅 ยอดรายวัน':d.group_by==='month'?'📅 ยอดรายเดือน':`🏷️ อันดับตาม${metric==='quantity'?'จำนวนชิ้น':metric==='gross'?'กำไรเฉพาะที่ทราบต้นทุน':'ยอดขาย'}`);
    for(const r of d.rows.slice(0,shown))lines.push(`${d.group_by==='day'?thaiDate(r.id):d.group_by==='month'?thaiDate(r.id+'-01').replace(/^1 /,''):String(r.name).slice(0,100)}: ${checkedMoney(r.total_satang)} บาท / ${r.quantity} ชิ้น`+
      (metric==='gross'?` / กำไรที่ทราบ ${checkedMoney(r.gross_known_satang)} บาท`+(r.known_sales_satang<r.total_satang?' (ต้นทุนไม่ครบ)':''):''));
    if(d.rows.length>shown)lines.push(`แสดง ${shown} รายการแรก กรุณาระบุช่วงวันที่ให้แคบลงเพื่อดูต่อ`);
    if(!t.bills)lines.push('ไม่พบยอดขายในช่วง/เงื่อนไขนี้ ไม่ได้หมายความว่ามีข้อมูลครบทุกวัน');
    lines.push('','ยอดบิลใช้งาน ไม่รวมบิลยกเลิก; ไม่ใช่ยอดส่งมอบเงิน');
    return footer(lines);
  }
  if(intent.tool==='purchase_draft'){
    if(!d.draft||!Array.isArray(d.groups)||d.money_unit!=='satang')throw Error('Invalid purchase draft');
    const lines=['📝 ร่างรายการสั่งซื้อ','F.T. พัฒนา',`เตรียมของ ${d.cover_days} วัน`,
      `อ้างอิงยอดขาย ${thaiDate(d.from)} – ${thaiDate(d.to)}`,''];
    let shown=0;
    for(const g of d.groups){
      if(shown>=5)break;
      lines.push(`🏢 บริษัท: ${String(g.supplier).slice(0,90)}${g.supplier_code?' ('+g.supplier_code+')':''}`);
      for(const r of g.items){
        if(shown++>=5)break;
        lines.push([r.id,String(r.name).slice(0,55),r.color,r.size].filter(Boolean).join(' · '),
          `พร้อมขาย: ${r.available} ชิ้น · เป้าหมาย: ${r.target} ชิ้น`,`เสนอซื้อเพิ่ม: ${r.buy_quantity} ชิ้น`);
        if(r.transfer_quantity>0)lines.push(`📦 เสนอเติมหน้าร้านจากกล่อง: ${r.transfer_quantity} ชิ้น`);
        if(r.needs_supplier_review)lines.push('⚠️ ตรวจบริษัท/สถานะก่อนสั่ง');
        lines.push('');
      }
    }
    if(d.total_items>5||d.next_offset!==null)lines.push('แสดงไม่เกิน 5 รายการ กรุณาระบุชื่อบริษัทหรือสินค้าเพื่อดูรายละเอียด');
    if(!d.total_items)lines.push('ไม่พบรายการที่เสนอเติม/ซื้อภายใต้เงื่อนไขนี้');
    lines.push(`รวมเสนอซื้อ ${d.total_buy_quantity} ชิ้น · ${d.total_items} รายการที่ต้องตรวจ`,
      `💵 ประมาณการ ${checkedMoney(d.known_estimated_satang)} บาท`, 'เฉพาะที่มีราคาซื้อล่าสุด ไม่ใช่ใบเสนอราคา');
    if(d.unpriced_items>0)lines.push(`⚠️ ยังไม่มีราคาซื้อ ${d.unpriced_items} รายการ`);
    if(d.excluded_unverified_zero_products)lines.push(`เว้น ${d.excluded_unverified_zero_products} สินค้ายอด 0 ไม่มีประวัติ รอตรวจนับ`);
    lines.push('','⚠️ เป็นร่าง ยังไม่ได้สั่งซื้อหรือแก้สต็อก','กรุณาตรวจยอดนับจริง คำสั่งซื้อเดิม และราคาก่อนสั่ง');
    return footer(lines);
  }
  if(intent.tool==='daily_report'){
    if(d.money_unit!=='satang'||!Number.isSafeInteger(d.total_satang)||!Number.isInteger(d.bills)||!Array.isArray(d.methods))throw Error('Invalid report data');
    const statuses={AUTO_CLOSED:'ปิดรอบแล้ว รอนับเงิน',COUNTED:'นับเงินแล้ว รอผู้จัดการยืนยัน',CONFIRMED:'ผู้จัดการยืนยันแล้ว'};
    if(!statuses[d.status])throw Error('Unknown round status');
    const lines=['📊 สรุปยอดขาย F.T. พัฒนา',`ประจำวันที่ ${thaiDate(d.date)}`,'',`💰 ยอดขาย ${money(d.total_satang)} บาท`,`🧾 จำนวน ${d.bills} บิล`,''];
    for(const m of d.methods)checkedMoney(m.total_satang);
    for(const method of ['เงินสด','พร้อมเพย์'])lines.push(`${method} ${money(d.methods.find(m=>m.method===method)?.total_satang??0)} บาท`);
    lines.push('',`🕔 ${statuses[d.status]}`,'ยอดบิลใช้งาน ไม่รวมบิลยกเลิก; เงินคืนแยกต่างหาก');
    return footer(lines);
  }
  if(!Array.isArray(d.rows))throw Error('Invalid stock data');
  const lines=[intent.low?'📦 สินค้าใกล้หมด':'📦 สต็อกสินค้า','F.T. พัฒนา',''];
  const products=new Map();
  for(const r of d.rows){
    if(!Number.isInteger(r.quantity)||!Number.isInteger(r.reserved))throw Error('Invalid stock quantity');
    if(!products.has(r.id))products.set(r.id,{...r,locations:{}});
    products.get(r.id).locations[r.location]={quantity:r.quantity,reserved:r.reserved};
  }
  for(const r of [...products.values()].slice(0,5)){
    lines.push([r.supplier,String(r.name).slice(0,65),r.color,r.size].filter(Boolean).join(' · '),`รหัส ${r.id}`);
    const stock=r.balances??r.locations;
    for(const [place,label] of [['shelf','หน้าร้าน'],['box','ในกล่อง']])lines.push(`${label}: ${stock[place]?stock[place].quantity+' ชิ้น':'ไม่ได้แสดงในผลค้นหานี้'}`);
    if(stock.shelf&&stock.box){
      for(const p of [stock.shelf,stock.box])if(!Number.isInteger(p.quantity)||!Number.isInteger(p.reserved)||p.quantity<p.reserved||p.reserved<0)throw Error('Invalid stock balance');
      const reserved=stock.shelf.reserved+stock.box.reserved;
      lines.push(`กันจอง: ${reserved} ชิ้น`,`✅ พร้อมขายรวม: ${stock.shelf.quantity+stock.box.quantity-reserved} ชิ้น`);
    }else lines.push('ยังไม่สรุปยอดพร้อมขายรวม เพราะข้อมูลสถานที่ไม่ครบ');
    lines.push('');
  }
  if(!d.rows.length)lines.push('ไม่พบสินค้าตามเงื่อนไข');
  if(products.size>5||d.next_offset!==null)lines.push('แสดงไม่เกิน 5 รายการ กรุณาระบุชื่อหรือรหัสสินค้าให้แคบลง');
  return footer(lines);
}
