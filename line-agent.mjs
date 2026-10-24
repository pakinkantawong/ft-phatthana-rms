// Raw LINE events arrive via n8n; verify before model use, persist deduplication/quota in PG.
import {createHash,createHmac,timingSafeEqual} from 'node:crypto';
import {classifyGemini,GEMINI_MODEL} from './gemini.mjs';
import {formatResult} from './agent-tools.mjs';
import {lineAccess} from './line-access.mjs';
const hash=x=>createHash('sha256').update(x).digest('hex');
export function validLineSignature(raw,signature,secret){
  if(!Buffer.isBuffer(raw)||!secret||typeof signature!=='string'||!/^[A-Za-z0-9+/]{43}=$/.test(signature))return false;
  return timingSafeEqual(Buffer.from(signature,'base64'),createHmac('sha256',secret).update(raw).digest());
}
export function cloudLineAgent({pool,clock,readTool,config={},classify=classifyGemini}){
  const enabled=Boolean(config.apiKey&&config.channelSecret&&/^U[a-f0-9]{32}$/.test(config.ownerId??''));
  const access=lineAccess({pool,ownerId:config.ownerId});
  const health=async(_req,res)=>{
    const schema=Boolean((await pool.query("SELECT to_regclass('public.automation_ai_events') IS NOT NULL AND to_regclass('public.automation_line_members') IS NOT NULL AS ready")).rows[0].ready);
    res.set('Cache-Control','no-store').json({provider:'gemini',model:GEMINI_MODEL,configured:enabled,ready:enabled&&schema});
  };
  async function reserve(id){
    const owner=hash(config.ownerId),event=hash(id),day=new Date(clock.now().getTime()+7*3600000).toISOString().slice(0,10);
    const c=await pool.connect();
    try{
      await c.query('BEGIN');
      await c.query("SET LOCAL lock_timeout='3s'");
      await c.query('SELECT pg_advisory_xact_lock(hashtextextended($1,0))',['line-agent:'+owner]);
      if((await c.query('SELECT 1 FROM automation_ai_events WHERE event_hash=$1',[event])).rowCount){await c.query('COMMIT');return 'duplicate';}
      const count=(await c.query('SELECT count(*)::int AS n FROM automation_ai_events WHERE owner_hash=$1 AND business_date=$2',[owner,day])).rows[0].n;
      if(count>=20){await c.query('COMMIT');return 'quota';}
      await c.query('INSERT INTO automation_ai_events(event_hash,owner_hash,business_date) VALUES($1,$2,$3)',[event,owner,day]);
      await c.query('COMMIT');return 'reserved';
    }catch(e){await c.query('ROLLBACK');throw e;}finally{c.release();}
  }
  const handle=async(req,res)=>{
    res.set('Cache-Control','no-store');
    if(!enabled)return res.status(503).json({error:'Cloud AI is not configured'});
    if(!validLineSignature(req.body,req.headers['x-line-signature'],config.channelSecret))return res.status(403).json({error:'Invalid LINE signature'});
    let input;try{input=JSON.parse(req.body.toString('utf8'));}catch{return res.status(400).json({error:'Invalid JSON'});}
    if(!Array.isArray(input.events)||input.events.length>10)return res.status(400).json({error:'Invalid LINE events'});
    const responses=[];
    for(const event of input.events){
      if(event.source?.type!=='user'||!/^U[a-f0-9]{32}$/.test(event.source.userId??''))continue;
      if(typeof event.webhookEventId!=='string'||!event.webhookEventId||event.webhookEventId.length>100||typeof event.replyToken!=='string'||!event.replyToken||event.replyToken.length>200)continue;
      const userId=event.source.userId;
      if(event.type==='follow'){
        if(await access.once(event.webhookEventId))responses.push({replyToken:event.replyToken,messages:[{type:'text',text:await access.role(userId)?'ยินดีต้อนรับสู่ F.T. พัฒนา\nบัญชีนี้มีสิทธิ์แล้ว ลองถามข้อมูลตามสิทธิ์ของคุณได้เลย':access.help}]});
        continue;
      }
      if(event.type!=='message'||event.message?.type!=='text'||typeof event.message.text!=='string'||!event.message.text.trim()||event.message.text.length>1000)continue;
      const command=await access.command(event.webhookEventId,userId,event.message.text.trim());
      if(command!==null){if(command)responses.push({replyToken:event.replyToken,messages:[{type:'text',text:command}]});continue;}
      if(!await access.role(userId)){
        if(await access.once(event.webhookEventId))responses.push({replyToken:event.replyToken,messages:[{type:'text',text:access.help}]});
        continue;
      }
      const state=await reserve(event.webhookEventId);
      if(state==='duplicate')continue;
      let text='โควตา AI วันนี้ครบแล้ว กรุณาลองใหม่วันถัดไป ระบบไม่ได้แก้ข้อมูลร้าน';
      if(state==='reserved')try{
        const intent=await classify(event.message.text,{apiKey:config.apiKey});
        if(!access.allows(await access.role(userId),intent.tool))text='บัญชีนี้ไม่มีสิทธิ์ดูข้อมูลประเภทนี้ พนักงานดูได้เฉพาะสต็อก กรุณาติดต่อเจ้าของร้านหากต้องการเปลี่ยนสิทธิ์';
        else if(intent.tool==='unsupported')text='ถามยอดขายรายวัน/สัปดาห์/เดือน/ปี สต็อก หรือขอร่างสั่งซื้อแยกบริษัทได้ ระบบไม่มีสิทธิ์สั่งซื้อจริงหรือแก้ข้อมูลร้าน';
        else text=formatResult(intent,await readTool(intent));
      }catch(e){text=e.status===409?'ช่วงวันที่ขอยังมีรอบไม่ปิดหรือยังไม่มีรอบปิด ลองถาม “ยอดขายวันนี้” เพื่อดูยอดระหว่างวัน หรือเลือกช่วงที่จบแล้ว':e.status===400?'กรุณาระบุช่วงวันที่ไม่เกิน 366 วัน หรือระบุบริษัท/สินค้าให้ชัดเจน':'ยังอ่านข้อมูลไม่ได้หรือโควตา AI ไม่พร้อม กรุณาลองใหม่ภายหลัง ระบบไม่ได้แก้ข้อมูลร้าน';}
      responses.push({replyToken:event.replyToken,messages:[{type:'text',text:text.slice(0,4500)}]});
    }
    res.json({responses});
  };
  return {handle,health};
}
