// Omise PromptPay: local Test mode, or explicitly enabled Live mode after merchant approval.
// Webhooks are hints: retrieve the event and charge from Omise before recording any money.
import { GatewayUnreachable, GatewaySignatureInvalid } from './gateway.mjs';
import { createHmac, timingSafeEqual } from 'node:crypto';
const API = 'https://api.omise.co';
export function createOmise({
  secretKey,
  mode = 'test',
  webhookSecret,
  now = () => new Date(),
  fetchImpl = fetch,
  remember = async () => {},
} = {}) {
  if (!['test', 'live'].includes(mode)) throw Error('Invalid Omise mode');
  const live = mode === 'live';
  const chargeId = live ? /^chrg_(?!test_)[a-zA-Z0-9]+$/ : /^chrg_test_[a-zA-Z0-9]+$/;
  const eventId = live ? /^evnt_(?!test_)[a-zA-Z0-9]+$/ : /^evnt_test_[a-zA-Z0-9]+$/;
  if (!(live ? /^skey_live_[a-zA-Z0-9]+$/ : /^skey_test_[a-zA-Z0-9]+$/).test(secretKey ?? ''))
    throw Error('Omise secret key must match the configured mode');
  let signatureKey = null;
  if (webhookSecret) {
    if (!/^[A-Za-z0-9+/]+={0,2}$/.test(webhookSecret)) throw Error('Invalid Omise webhook secret');
    signatureKey = Buffer.from(webhookSecret, 'base64');
    if (
      signatureKey.length < 16 ||
      signatureKey.toString('base64').replace(/=+$/, '') !== webhookSecret.replace(/=+$/, '')
    )
      throw Error('Invalid Omise webhook secret');
  }
  if (live && !signatureKey) throw Error('Live Omise requires a webhook signing secret');
  function verifySignature(raw, headers) {
    if (!signatureKey) return;
    const timestamp = String(headers['omise-signature-timestamp'] ?? '');
    const signatures = String(headers['omise-signature'] ?? '')
      .split(',')
      .map(s => s.trim());
    if (!/^\d{10,}$/.test(timestamp) || Math.abs(now().getTime() / 1000 - Number(timestamp)) > 300)
      throw new GatewaySignatureInvalid('Invalid Omise webhook timestamp');
    const expected = createHmac('sha256', signatureKey)
      .update(timestamp + '.')
      .update(raw)
      .digest();
    if (
      !signatures
        .slice(0, 2)
        .some(s => /^[0-9a-fA-F]{64}$/.test(s) && timingSafeEqual(Buffer.from(s, 'hex'), expected))
    )
      throw new GatewaySignatureInvalid('Invalid Omise webhook signature');
  }
  const authorization = 'Basic ' + Buffer.from(secretKey + ':').toString('base64');
  async function request(route, body, signal) {
    try {
      const response = await fetchImpl(API + route, {
        method: body ? 'POST' : 'GET',
        redirect: 'error',
        headers: {
          Authorization: authorization,
          'Omise-Version': '2019-05-29',
          ...(body ? { 'Content-Type': 'application/x-www-form-urlencoded' } : {}),
        },
        ...(body ? { body: new URLSearchParams(body).toString() } : {}),
        signal: signal ? AbortSignal.any([signal,AbortSignal.timeout(15000)]) : AbortSignal.timeout(15000),
      });
      if (!response.ok) throw Error('unavailable');
      return await response.json();
    } catch {
      throw new GatewayUnreachable('Omise did not provide a verified answer');
    }
  }
  function validate(charge, internalRef) {
    if (
      !chargeId.test(charge?.id ?? '') ||
      charge.livemode !== live ||
      charge.source?.type !== 'promptpay' ||
      charge.currency?.toUpperCase() !== 'THB' ||
      !Number.isSafeInteger(charge.amount) ||
      charge.amount <= 0 ||
      !/^FTQ[0-9]{6}-[0-9]+$/.test(charge.metadata?.internal_ref ?? '') ||
      (internalRef && charge.metadata.internal_ref !== internalRef)
    )
      throw new GatewayUnreachable('Omise charge identity or payment details did not match');
    return charge;
  }
  function answer(charge) {
    const status = { pending: 'PENDING', successful: 'PAID', failed: 'FAILED', expired: 'EXPIRED' }[
      charge.status
    ];
    if (
      !status ||
      (status === 'PAID' &&
        (charge.paid !== true || !charge.paid_at || !Number.isFinite(Date.parse(charge.paid_at))))
    )
      throw new GatewayUnreachable('Omise charge status could not be verified');
    return { status, providerRef: charge.id, amount: charge.amount, currency: 'THB', paidAt: charge.paid_at };
  }
  async function image(charge) {
    const raw = charge.source?.scannable_code?.raw_data;
    if (typeof raw === 'string' && /^000201/.test(raw) && raw.length < 1000) return raw;
    const uri = charge.source?.scannable_code?.image?.download_uri;
    let url;
    try {
      url = new URL(uri);
    } catch {
      throw new GatewayUnreachable('Omise QR is unavailable');
    }
    if (
      url.origin !== API ||
      url.username ||
      url.password ||
      !url.pathname.startsWith('/charges/' + charge.id + '/documents/')
    )
      throw new GatewayUnreachable('Omise QR image address was rejected');
    try {
      // Omise's signed document link redirects to its own S3 bucket. Never forward API auth.
      let r;
      for (let redirects = 0; redirects < 3; redirects++) {
        r = await fetchImpl(url.href, { redirect: 'manual', signal: AbortSignal.timeout(15000) });
        if (![301, 302, 303, 307, 308].includes(r.status)) break;
        const location = r.headers.get('location');
        if (!location) throw Error('missing redirect');
        const next = new URL(location, url);
        if (
          next.protocol !== 'https:' ||
          next.username ||
          next.password ||
          next.port ||
          next.hostname !== 'omise-gateway-production.s3.ap-southeast-1.amazonaws.com'
        )
          throw Error('unexpected QR image host');
        url = next;
      }
      if (!r.ok || r.headers.get('content-type')?.split(';')[0] !== 'image/png') throw Error('invalid image');
      const reader = r.body.getReader(),
        chunks = [];
      let size = 0;
      for (;;) {
        const { done, value } = await reader.read();
        if (done) break;
        size += value.length;
        if (size > 2 * 1024 * 1024) {
          await reader.cancel();
          throw Error('large image');
        }
        chunks.push(Buffer.from(value));
      }
      const png = Buffer.concat(chunks);
      if (!png.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10])))
        throw Error('invalid PNG');
      return 'data:image/png;base64,' + png.toString('base64');
    } catch {
      throw new GatewayUnreachable('Omise QR image is unavailable');
    }
  }
  const money=v=>Number.isSafeInteger(v)&&v>=0;
  const date=v=>typeof v==='string'&&Number.isFinite(Date.parse(v));
  const transferId=live?/^trsf_(?!test_)[a-z0-9]+$/:/^trsf_test_[a-z0-9]+$/;
  const recipientId=live?/^recp_(?!test_)[a-z0-9]+$/:/^recp_test_[a-z0-9]+$/;
  const recipients=new Map();
  async function readTransfer(t,signal) {
    if(!transferId.test(t?.id??'')||t.object!=='transfer'||t.livemode!==live||!date(t.created_at))throw new GatewayUnreachable('Invalid Omise transfer');
    if(typeof t.currency!=='string'||!/^\w{3}$/.test(t.currency))throw new GatewayUnreachable('Invalid Omise transfer currency');
    if(t.currency.toUpperCase()!=='THB')return null;
    const rid=typeof t.recipient==='string'?t.recipient:t.recipient?.id;
    if(!recipientId.test(rid??''))throw new GatewayUnreachable('Invalid Omise recipient');
    let cached=recipients.get(rid);
    if(!cached||now().getTime()-cached.at>300000){
      const recipient=await request('/recipients/'+rid,undefined,signal);
      if(recipient.id!==rid||recipient.object!=='recipient'||recipient.livemode!==live||typeof recipient.default!=='boolean')throw new GatewayUnreachable('Invalid Omise recipient');
      cached={at:now().getTime(),isDefault:recipient.default};recipients.set(rid,cached);
    }
    if(!cached.isDefault)return null;
    if(![t.amount,t.fee,t.fee_vat,t.net].every(money)||t.amount<=0||t.net+t.fee+t.fee_vat!==t.amount||
      (t.total_fee!=null&&t.total_fee!==t.fee+t.fee_vat)||typeof t.paid!=='boolean'||typeof t.sent!=='boolean'||typeof t.deleted!=='boolean'||(t.paid&&!date(t.paid_at)))throw new GatewayUnreachable('Invalid Omise transfer amounts');
    return {id:t.id,livemode:live,created_at:t.created_at,paid_at:t.paid?t.paid_at:null,
      status:t.paid?'PAID':t.deleted?'CANCELLED':t.failure_code?'FAILED':t.sent?'PROCESSING':'PENDING',
      gross:t.amount,fee:t.fee,fee_vat:t.fee_vat,deposited:t.net,recipient:rid,
      bank:typeof t.bank_account?.brand==='string'?t.bank_account.brand.slice(0,100):''};
  }
  const finance={
    async listTransfers({from,to,offset=0,signal}) {
      const q=new URLSearchParams({from,to,offset:String(offset),limit:'100',order:'chronological'});
      const page=await request('/transfers?'+q,undefined,signal);
      if(page.object!=='list'||!Array.isArray(page.data)||page.data.length>100||!Number.isSafeInteger(page.total)||page.total<0||page.offset!==offset||(page.data.length>0&&offset+page.data.length>page.total))throw new GatewayUnreachable('Invalid Omise transfer list');
      const rows=[];for(const t of page.data){const row=await readTransfer(t,signal);if(row)rows.push(row);}
      return {rows,total:page.total,scanned:page.data.length};
    },
    async transfer({id,signal}) {
      if(!transferId.test(id??''))throw new GatewayUnreachable('Invalid Omise transfer reference');
      const t=await request('/transfers/'+id,undefined,signal);
      if(t.id!==id)throw new GatewayUnreachable('Invalid Omise transfer reference');
      return readTransfer(t,signal);
    },
    async charge({providerRef,internalRef,amount,signal}) {
      if(!chargeId.test(providerRef??''))throw new GatewayUnreachable('Invalid Omise charge reference');
      const t=validate(await request('/charges/'+providerRef,undefined,signal),internalRef);
      if(t.id!==providerRef||t.amount!==amount||t.status!=='successful'||t.paid!==true||!date(t.paid_at)||![t.fee,t.fee_vat,t.net].every(money)||t.net+t.fee+t.fee_vat!==t.amount)throw new GatewayUnreachable('Invalid Omise charge fees');
      return {amount:t.amount,fee:t.fee,fee_vat:t.fee_vat,net:t.net,paid_at:t.paid_at};
    },
  };
  return {
    provider: 'OMISE',
    finance,
    simulated: false,
    testMode: !live,
    async create({ internalRef, amount, expiresAt }) {
      const charge = validate(
        await request('/charges', {
          amount: String(amount),
          currency: 'THB',
          'source[type]': 'promptpay',
          'source[qr_settings][image_type]': 'png',
          expires_at: expiresAt.toISOString(),
          ref_id: internalRef,
          'metadata[internal_ref]': internalRef,
          description: internalRef,
        }),
        internalRef,
      );
      if (charge.amount !== amount || !Number.isFinite(Date.parse(charge.expires_at)))
        throw new GatewayUnreachable('Omise charge amount or expiry did not match');
      // Remember the charge before downloading the image, so a download timeout is recoverable.
      await remember(internalRef, charge.id);
      return {
        providerRef: charge.id,
        qrPayload: await image(charge),
        expiresAt: new Date(charge.expires_at),
      };
    },
    async inquire({ providerRef, internalRef }) {
      // A lost create response is unknown, never proof that no charge was made.
      if (!chargeId.test(providerRef ?? ''))
        throw new GatewayUnreachable('Omise charge reference is not yet known');
      const charge = validate(await request('/charges/' + providerRef), internalRef);
      if (charge.id !== providerRef) throw new GatewayUnreachable('Omise returned another charge');
      const a = answer(charge);
      if (a.status === 'PENDING') a.qrPayload = await image(charge);
      return a;
    },
    async authenticate(raw, headers = {}) {
      verifySignature(raw, headers);
      const hint = JSON.parse(raw.toString('utf8'));
      if (!eventId.test(hint?.id ?? '')) throw Error('invalid event');
      const event = await request('/events/' + hint.id);
      if (event.id !== hint.id || event.livemode !== live)
        throw Error('invalid event');
      if (!['charge.complete', 'charge.expire'].includes(event.key)) return null;
      if(!chargeId.test(event.data?.id??''))throw Error('invalid charge');
      const charge = validate(await request('/charges/' + event.data.id));
      if (charge.id !== event.data.id) throw Error('invalid charge');
      const a = answer(charge);
      if (a.status === 'PENDING') return null;
      return {
        eventId: event.id,
        type: a.status,
        providerRef: charge.id,
        internalRef: charge.metadata.internal_ref,
        amount: charge.amount,
        currency: 'THB',
        occurredAt: a.paidAt ?? event.created_at,
      };
    },
  };
}
export function configuredGateway(pool, env = process.env) {
  const provider = env.PAYMENT_PROVIDER ?? 'SIMULATOR';
  if (provider === 'SIMULATOR') return null;
  if (provider !== 'OMISE') throw Error('Unsupported PAYMENT_PROVIDER');
  const mode = env.OMISE_MODE ?? 'test';
  if (!['test', 'live'].includes(mode)) throw Error('Invalid Omise mode');
  let databaseHost;
  if (env.DATABASE_URL) {
    try {
      databaseHost = new URL(env.DATABASE_URL).hostname;
    } catch {
      throw Error('Invalid database configuration for Omise');
    }
  }
  const local = ['127.0.0.1', 'localhost', '[::1]'].includes(databaseHost);
  if (mode === 'test' && ((databaseHost && !local) || env.REQUIRE_CLOUD === 'true'))
    throw Error('Omise test mode must use the local test database, never the live shop');
  if (mode === 'live') {
    if (env.OMISE_LIVE_APPROVED !== 'true')
      throw Error('Confirm Omise live merchant approval before enabling live payments');
    if (!databaseHost || local || env.REQUIRE_CLOUD !== 'true')
      throw Error('Live payments require the production cloud database');
    let base;
    try {
      base = new URL(env.PUBLIC_BASE_URL);
    } catch {
      throw Error('Configure the permanent HTTPS shop address');
    }
    if (
      base.origin !== 'https://ft-phatthana-rms.onrender.com' ||
      base.username ||
      base.password ||
      base.search ||
      base.hash ||
      base.pathname !== '/'
    )
      throw Error('Live payments require the approved permanent HTTPS shop address');
  }
  return createOmise({
    secretKey: env.OMISE_SECRET_KEY,
    mode,
    webhookSecret: env.OMISE_WEBHOOK_SECRET,
    remember: (ref, id) =>
      pool.query(
        "UPDATE gateway_payments SET provider_ref=$2 WHERE internal_ref=$1 AND provider='OMISE' AND provider_ref IS NULL",
        [ref, id],
      ),
  });
}
