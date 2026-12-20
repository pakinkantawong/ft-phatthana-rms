import { createHmac, randomBytes, randomUUID, timingSafeEqual } from 'node:crypto';
import { isIP } from 'node:net';
import argon2 from 'argon2';
import { z } from 'zod';
import { ipKeyGenerator, rateLimit } from 'express-rate-limit';

export const SESSION_COOKIE = 'ft_session';
/** The visitor's address. On Render every request comes through Cloudflare, which writes this header
 * itself and refuses a request that brings its own; X-Forwarded-For there ends in Cloudflare's
 * address, which many visitors share. Anywhere else the header is not trusted. */
export function visitorAddress(req, onRender = process.env.RENDER === 'true') {
  const named=onRender?req.headers['cf-connecting-ip']:null;
  return typeof named==='string'&&isIP(named)?named:req.ip;
}
export function mountAuth({app,pool,secret,https,ApiError,cleanUsername,sockets,recordDenial}) {
  const cookieOptions={httpOnly:true,secure:https,sameSite:'strict',path:'/'};
  const invalid=()=>new ApiError(401,'กรุณาเข้าสู่ระบบใหม่');
  const wrong='รหัสพนักงานหรือรหัสผ่านไม่ถูกต้อง';
  const locked='ลองเข้าสู่ระบบใหม่หลังสิ้นสุดช่วงจำกัด 5 นาที';
  const dummy=argon2.hash(randomBytes(32),{type:argon2.argon2id});
  function originOK(req) {
    if (!req.headers.origin) return true;
    return req.headers.origin===`${req.protocol??(https?'https':'http')}://${req.headers.host}`;
  }
  function cookie(req) {
    const values=(req.headers.cookie??'').split(';').map(s=>s.trim()).filter(s=>s.startsWith(SESSION_COOKIE+'='));
    if(values.length!==1)return '';
    const value=values[0].slice(SESSION_COOKIE.length+1);
    return /^[a-f0-9-]{36}$/.test(value)?value:'';
  }
  const same=(a,b)=>typeof a==='string'&&typeof b==='string'&&/^[a-f0-9]{64}$/.test(a)&&/^[a-f0-9]{64}$/.test(b)&&timingSafeEqual(Buffer.from(a),Buffer.from(b));
  async function authenticate(req) {
    const id=cookie(req);
    if(!id)throw invalid();
    const row=(await pool.query(`SELECT u.id,u.name,u.role,s.id AS session,s.csrf_token FROM sessions s
      JOIN users u ON u.id=s.user_id WHERE s.id=$1 AND u.active AND s.csrf_token IS NOT NULL
      AND s.expires_at>now() AND s.created_at>now()-interval '8 hours'
      AND s.last_seen_at>now()-interval '30 minutes'`,[id])).rows[0];
    if(!row)throw invalid();
    return row;
  }
  // Each try checks a password hash, which is slow on purpose: one address may try only so often,
  // whichever names it uses (the lock above is per name and address).
  const loginLimit=rateLimit({windowMs:60000,limit:Number(process.env.LOGIN_LIMIT_PER_MINUTE??'30'),standardHeaders:true,legacyHeaders:false,
    keyGenerator:req=>ipKeyGenerator(visitorAddress(req)),
    handler:(req,res)=>res.set('Cache-Control','no-store').status(429).json({error:locked})});
  app.post('/api/auth/login',loginLimit,async(req,res)=>{
    if(!originOK(req))throw new ApiError(403,'ไม่อนุญาตคำขอข้ามเว็บไซต์');
    const b=z.object({username:z.string().min(1).max(80),password:z.string().min(1).max(128)}).parse(req.body);
    const username=cleanUsername(b.username);
    // One home or phone holds a whole block of IPv6 addresses: the block counts as one, as in loginLimit.
    const address=ipKeyGenerator(visitorAddress(req));
    const key=createHmac('sha256',secret).update(JSON.stringify([username,address])).digest('hex');
    const c=await pool.connect();let result,status,sessionId;
    try {
      await c.query('BEGIN');
      await c.query('SELECT pg_advisory_xact_lock(hashtextextended($1,0))',[key]);
      const attempt=(await c.query("SELECT attempts FROM login_failures WHERE key_hash=$1 AND window_started_at>now()-interval '5 minutes'",[key])).rows[0];
      if(attempt?.attempts>=5){status=429;result={error:locked};}
      else {
        const user=(await c.query('SELECT * FROM users WHERE username=$1 AND active=true',[username])).rows[0];
        const valid=await argon2.verify(user?.password_hash??await dummy,b.password);
        if(!user||!valid){
          const failed=(await c.query(`INSERT INTO login_failures(key_hash,user_id,attempts,window_started_at) VALUES($1,$2,1,now())
            ON CONFLICT(key_hash) DO UPDATE SET
            attempts=CASE WHEN login_failures.window_started_at<=now()-interval '5 minutes' THEN 1 ELSE login_failures.attempts+1 END,
            window_started_at=CASE WHEN login_failures.window_started_at<=now()-interval '5 minutes' THEN now() ELSE login_failures.window_started_at END
            RETURNING attempts`,[key,user?.id??null])).rows[0];
          status=failed.attempts>=5?429:401;result={error:status===429?locked:wrong};
        }else {
          await c.query('DELETE FROM login_failures WHERE key_hash=$1',[key]);
          // DR-04: sign-in data is kept 30 days; each sign-in clears what is older.
          await c.query("DELETE FROM sessions WHERE expires_at<now()-interval '30 days'");
          await c.query("DELETE FROM login_failures WHERE window_started_at<now()-interval '30 days'");
          const id=randomUUID(),csrf=randomBytes(32).toString('hex');
          await c.query("INSERT INTO sessions(id,user_id,expires_at,csrf_token) VALUES($1,$2,now()+interval '8 hours',$3)",[id,user.id,csrf]);
          sessionId=id;
          status=200;result={csrf_token:csrf,user:{id:user.id,name:user.name,role:user.role}};
        }
      }
      await c.query('COMMIT');
    }catch(e){await c.query('ROLLBACK');throw e;}finally{c.release();}
    if(sessionId)res.cookie(SESSION_COOKIE,sessionId,{...cookieOptions,maxAge:8*3600000});
    else await recordDenial(null, status, '/api/auth/login');
    res.set('Cache-Control','no-store').status(status).json(result);
  });
  app.use('/api',async(req,res,next)=>{
    req.user=await authenticate(req);
    if(!['GET','HEAD','OPTIONS'].includes(req.method)) {
      if(!originOK(req)||!same(req.headers['x-csrf-token'],req.user.csrf_token))throw new ApiError(403,'คำขอหมดอายุ กรุณาโหลดหน้าใหม่');
    }
    // Background stock refreshes do not extend a user's idle session.
    if(req.headers['x-user-activity']==='1'||!['GET','HEAD','OPTIONS'].includes(req.method))
      await pool.query('UPDATE sessions SET last_seen_at=now() WHERE id=$1',[req.user.session]);
    res.set('Cache-Control','no-store');next();
  });
  app.get('/api/auth/me',(req,res)=>res.json({user:{id:req.user.id,name:req.user.name,role:req.user.role},csrf_token:req.user.csrf_token}));
  app.post('/api/auth/activity',(req,res)=>res.json({ok:true}));
  app.post('/api/auth/logout',async(req,res)=>{
    await pool.query(
      `WITH ended AS (DELETE FROM sessions WHERE id=$1 RETURNING user_id)
       INSERT INTO audit_logs(actor,action,reference)
       SELECT user_id,'auth.logout',$2 FROM ended`,
      [req.user.session,randomUUID()],
    );
    for(const client of sockets)if(client.user?.session===req.user.session)client.close(1008,'Logout');
    res.clearCookie(SESSION_COOKIE,cookieOptions).json({ok:true});
  });
  return {authenticate,originOK,same};
}
