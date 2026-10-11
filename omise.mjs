// Omise PromptPay adapter. Test keys only until the shop's live application is approved.
// Webhooks are hints: retrieve the event and charge from Omise before recording any money.
import { GatewayUnreachable } from './gateway.mjs';
const API = 'https://api.omise.co';
const chargeId = /^chrg_test_[a-zA-Z0-9]+$/;
const eventId = /^evnt_test_[a-zA-Z0-9]+$/;
export function createOmise({ secretKey, fetchImpl = fetch, remember = async () => {} } = {}) {
  if (!/^skey_test_[a-zA-Z0-9]+$/.test(secretKey ?? ''))
    throw Error('Omise requires a test secret key; live payments are not enabled');
  const authorization = 'Basic ' + Buffer.from(secretKey + ':').toString('base64');
  async function request(route, body) {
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
        signal: AbortSignal.timeout(15000),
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
      charge.livemode !== false ||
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
  return {
    provider: 'OMISE',
    simulated: false,
    testMode: true,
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
    async authenticate(raw) {
      const hint = JSON.parse(raw.toString('utf8'));
      if (!eventId.test(hint?.id ?? '')) throw Error('invalid event');
      const event = await request('/events/' + hint.id);
      if (event.id !== hint.id || event.livemode !== false || !chargeId.test(event.data?.id ?? ''))
        throw Error('invalid event');
      if (!['charge.complete', 'charge.expire'].includes(event.key)) return null;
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
  if (env.DATABASE_URL) {
    let databaseHost;
    try {
      databaseHost = new URL(env.DATABASE_URL).hostname;
    } catch {
      throw Error('Omise test mode requires a local test database');
    }
    if (!['127.0.0.1', 'localhost', '[::1]'].includes(databaseHost))
      throw Error('Omise test mode must not use a remote shop database');
  }
  if (env.REQUIRE_CLOUD === 'true')
    throw Error('Omise test mode must use the local test database, never the live shop');
  if (provider !== 'OMISE') throw Error('Unsupported PAYMENT_PROVIDER');
  return createOmise({
    secretKey: env.OMISE_SECRET_KEY,
    remember: (ref, id) =>
      pool.query(
        "UPDATE gateway_payments SET provider_ref=$2 WHERE internal_ref=$1 AND provider='OMISE' AND provider_ref IS NULL",
        [ref, id],
      ),
  });
}
