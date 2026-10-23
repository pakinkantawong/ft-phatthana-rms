// Read-only shop tools and deterministic response formatting shared by Gemini.


export const schema = {type:'object',additionalProperties:false,required:['tool','date','query','low'],properties:{
  tool:{type:'string',enum:['daily_report','stock','unsupported']},
  date:{type:['string','null']},query:{type:'string',maxLength:80},low:{type:'boolean'}
}};
export function validateIntent(x) {
  if(!x || Object.keys(x).some(k=>!['tool','date','query','low'].includes(k)) ||
    !['daily_report','stock','unsupported'].includes(x.tool) || typeof x.low!=='boolean' ||
    typeof x.query!=='string' || x.query.length>80 || !(x.date===null ||
      (typeof x.date==='string' && /^\d{4}-\d{2}-\d{2}$/.test(x.date) &&
        Number.isFinite(Date.parse(x.date+'T00:00:00Z')) && new Date(x.date+'T00:00:00Z').toISOString().slice(0,10)===x.date)))
    throw Error('Invalid AI tool selection');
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
