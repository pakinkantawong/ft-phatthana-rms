import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHmac } from 'node:crypto';
import { createOmise, configuredGateway } from '../omise.mjs';
import { GatewayUnreachable, GatewaySignatureInvalid } from '../gateway.mjs';
const ref = 'FTQ261011-00001';
const charge = (extra = {}) => ({
  object: 'charge',
  id: 'chrg_test_abc123',
  livemode: false,
  amount: 18000,
  currency: 'THB',
  source: { type: 'promptpay', scannable_code: { raw_data: '000201010212TEST' } },
  metadata: { internal_ref: ref },
  status: 'pending',
  paid: false,
  paid_at: null,
  expires_at: '2026-10-11T10:10:00Z',
  ...extra,
});
const json = value =>
  new Response(JSON.stringify(value), { headers: { 'content-type': 'application/json' } });
test('Omise accepts test keys only, rejects live keys and refuses a cloud shop database', () => {
  assert.throws(() => createOmise({ secretKey: 'skey_live_notallowed' }));
  assert.throws(() =>
    configuredGateway(
      {},
      { PAYMENT_PROVIDER: 'OMISE', OMISE_SECRET_KEY: 'skey_test_fake', REQUIRE_CLOUD: 'true' },
    ),
  );
  assert.throws(() => configuredGateway({}, { PAYMENT_PROVIDER: 'UNKNOWN' }));
  assert.throws(() =>
    configuredGateway(
      {},
      {
        PAYMENT_PROVIDER: 'OMISE',
        OMISE_SECRET_KEY: 'skey_test_fake',
        DATABASE_URL: 'postgresql://test@cloud.invalid/shop',
      },
    ),
  );
  assert.equal(configuredGateway({}, {}), null);
});
test('Omise create sets the amount, expiry, PromptPay and stable ref_id, remembering the charge before its QR', async () => {
  let saved = false;
  const gateway = createOmise({
    secretKey: 'skey_test_fake',
    remember: async (r, id) => {
      assert.equal(r, ref);
      assert.equal(id, 'chrg_test_abc123');
      saved = true;
    },
    fetchImpl: async (url, init) => {
      assert.equal(url, 'https://api.omise.co/charges');
      const b = new URLSearchParams(init.body);
      assert.equal(b.get('amount'), '18000');
      assert.equal(b.get('source[type]'), 'promptpay');
      assert.equal(b.get('ref_id'), ref);
      assert.equal(b.get('metadata[internal_ref]'), ref);
      assert.equal(b.get('expires_at'), '2026-10-11T10:10:00.000Z');
      return json(charge());
    },
  });
  const r = await gateway.create({
    internalRef: ref,
    amount: 18000,
    expiresAt: new Date('2026-10-11T10:10:00Z'),
  });
  assert.equal(saved, true);
  assert.equal(r.qrPayload, '000201010212TEST');
});
test('Omise inquiry rejects a mismatched reference, currency, live charge and unconfirmed success', async () => {
  for (const c of [
    charge({ metadata: { internal_ref: 'FTQ261011-99999' } }),
    charge({ currency: 'USD' }),
    charge({ livemode: true }),
    charge({ status: 'successful', paid: false }),
  ]) {
    const g = createOmise({ secretKey: 'skey_test_fake', fetchImpl: async () => json(c) });
    await assert.rejects(
      g.inquire({ providerRef: 'chrg_test_abc123', internalRef: ref }),
      GatewayUnreachable,
    );
  }
});
test('Omise timeout or unknown charge ID stays unknown; never declares an unpaid charge', async () => {
  const g = createOmise({
    secretKey: 'skey_test_fake',
    fetchImpl: async () => {
      throw Error('timeout');
    },
  });
  await assert.rejects(g.inquire({ internalRef: ref }), GatewayUnreachable);
  await assert.rejects(g.inquire({ providerRef: 'chrg_test_abc123', internalRef: ref }), GatewayUnreachable);
});
test('Omise webhook uses retrieved event and current charge, ignoring forged paid details', async () => {
  const g = createOmise({
    secretKey: 'skey_test_fake',
    fetchImpl: async url =>
      json(
        url.includes('/events/')
          ? {
              id: 'evnt_test_event1',
              livemode: false,
              key: 'charge.complete',
              created_at: '2026-10-11T10:01:00Z',
              data: { id: 'chrg_test_abc123' },
            }
          : charge({ status: 'failed' }),
      ),
  });
  const e = await g.authenticate(
    Buffer.from(JSON.stringify({ id: 'evnt_test_event1', data: { status: 'successful', amount: 1 } })),
  );
  assert.equal(e.type, 'FAILED');
  assert.equal(e.amount, 18000);
  assert.equal(e.internalRef, ref);
});
test('Omise paid inquiry requires authoritative paid status and preserves the full gross amount', async () => {
  const g = createOmise({
    secretKey: 'skey_test_fake',
    fetchImpl: async () =>
      json(charge({ status: 'successful', paid: true, paid_at: '2026-10-11T10:01:00Z', net: 17682 })),
  });
  const e = await g.inquire({ providerRef: 'chrg_test_abc123', internalRef: ref });
  assert.equal(e.status, 'PAID');
  assert.equal(e.amount, 18000);
  assert.equal(e.currency, 'THB');
});
test('Omise QR download rejects another host without sending its key', async () => {
  let calls = 0;
  const g = createOmise({
    secretKey: 'skey_test_fake',
    fetchImpl: async () => {
      calls++;
      return json(
        charge({
          source: {
            type: 'promptpay',
            scannable_code: { image: { download_uri: 'https://attacker.invalid/image.png' } },
          },
        }),
      );
    },
  });
  await assert.rejects(
    g.create({ internalRef: ref, amount: 18000, expiresAt: new Date('2026-10-11T10:10:00Z') }),
    GatewayUnreachable,
  );
  assert.equal(calls, 1);
});
test('Omise PNG download sends no auth key and is represented as an image, not a QR URL', async () => {
  const png = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10, 0]);
  const g = createOmise({
    secretKey: 'skey_test_fake',
    fetchImpl: async (url, init) => {
      if (url.endsWith('/charges'))
        return json(
          charge({
            source: {
              type: 'promptpay',
              scannable_code: {
                image: {
                  download_uri:
                    'https://api.omise.co/charges/chrg_test_abc123/documents/docu_test_abc/downloads/abc',
                },
              },
            },
          }),
        );
      assert.equal(init.headers, undefined);
      return new Response(png, { headers: { 'content-type': 'image/png' } });
    },
  });
  const e = await g.create({ internalRef: ref, amount: 18000, expiresAt: new Date('2026-10-11T10:10:00Z') });
  assert.equal(e.qrPayload, 'data:image/png;base64,' + png.toString('base64'));
});

test('Omise QR follows only the observed Omise S3 redirect without authorization', async () => {
  const png = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10, 0]);
  for (const host of ['omise-gateway-production.s3.ap-southeast-1.amazonaws.com', 'attacker.invalid']) {
    let requests = 0;
    const g = createOmise({
      secretKey: 'skey_test_fake',
      fetchImpl: async (url, init) => {
        requests++;
        if (url.endsWith('/charges'))
          return json(
            charge({
              source: {
                type: 'promptpay',
                scannable_code: {
                  image: {
                    download_uri:
                      'https://api.omise.co/charges/chrg_test_abc123/documents/docu_test_abc/downloads/abc',
                  },
                },
              },
            }),
          );
        assert.equal(init.headers, undefined);
        if (url.startsWith('https://api.omise.co/'))
          return new Response(null, {
            status: 302,
            headers: { location: 'https://' + host + '/qr.png?signature=test' },
          });
        return new Response(png, { headers: { 'content-type': 'image/png' } });
      },
    });
    const create = () =>
      g.create({ internalRef: ref, amount: 18000, expiresAt: new Date('2026-10-11T10:10:00Z') });
    if (host === 'attacker.invalid') {
      await assert.rejects(create(), GatewayUnreachable);
      assert.equal(requests, 2);
    } else {
      assert.match((await create()).qrPayload, /^data:image\/png;base64,/);
      assert.equal(requests, 3);
    }
  }
});

test('Omise live mode requires approval, production HTTPS, live key and webhook secret', () => {
  const env = {
    PAYMENT_PROVIDER: 'OMISE',
    OMISE_MODE: 'live',
    OMISE_LIVE_APPROVED: 'true',
    REQUIRE_CLOUD: 'true',
    DATABASE_URL: 'postgresql://example:fake@cloud.invalid/shop',
    PUBLIC_BASE_URL: 'https://ft-phatthana-rms.onrender.com',
    OMISE_SECRET_KEY: 'skey_live_fake',
    OMISE_WEBHOOK_SECRET: Buffer.alloc(32, 7).toString('base64'),
  };
  assert.equal(configuredGateway({}, env).testMode, false);
  for (const extra of [
    { OMISE_LIVE_APPROVED: '' },
    { PUBLIC_BASE_URL: 'http://127.0.0.1:3200' },
    { DATABASE_URL: 'postgresql://fake:fake@127.0.0.1/shop' },
    { OMISE_SECRET_KEY: 'skey_test_fake' },
    { OMISE_WEBHOOK_SECRET: '' },
    { REQUIRE_CLOUD: 'false' },
    { OMISE_MODE: 'invalid' },
  ]) {
    assert.throws(() => configuredGateway({}, { ...env, ...extra }));
  }
});
test('Omise live signatures verify raw body, timestamp and rotated signatures before any API request', async () => {
  const date = new Date('2026-10-11T12:00:00Z'),
    key = Buffer.alloc(32, 7),
    secret = key.toString('base64');
  const raw = Buffer.from(JSON.stringify({ id: 'evnt_live123' })),
    timestamp = String(date.getTime() / 1000);
  const signature = createHmac('sha256', key)
    .update(timestamp + '.')
    .update(raw)
    .digest('hex');
  let calls = 0;
  const g = createOmise({
    mode: 'live',
    secretKey: 'skey_live_fake',
    webhookSecret: secret,
    now: () => date,
    fetchImpl: async url => {
      calls++;
      return json(
        url.includes('/events/')
          ? {
              id: 'evnt_live123',
              livemode: true,
              key: 'charge.complete',
              created_at: date.toISOString(),
              data: { id: 'chrg_live123' },
            }
          : charge({
              id: 'chrg_live123',
              livemode: true,
              status: 'successful',
              paid: true,
              paid_at: date.toISOString(),
            }),
      );
    },
  });
  for (const headers of [
    {},
    { 'omise-signature': signature, 'omise-signature-timestamp': String(Number(timestamp) - 1000) },
    { 'omise-signature': '0'.repeat(64), 'omise-signature-timestamp': timestamp },
  ]) {
    await assert.rejects(g.authenticate(raw, headers), GatewaySignatureInvalid);
    assert.equal(calls, 0);
  }
  const headers = {
    'omise-signature': '0'.repeat(64) + ',' + signature,
    'omise-signature-timestamp': timestamp,
  };
  assert.equal((await g.authenticate(raw, headers)).type, 'PAID');
  assert.equal(calls, 2);
  await assert.rejects(g.authenticate(Buffer.from('{"id":"evnt_other"}'), headers), GatewaySignatureInvalid);
  assert.equal(calls, 2);
  const testRaw = Buffer.from('{"id":"evnt_test_example"}');
  await assert.rejects(
    g.authenticate(testRaw, {
      'omise-signature': createHmac('sha256', key)
        .update(timestamp + '.')
        .update(testRaw)
        .digest('hex'),
      'omise-signature-timestamp': timestamp,
    }),
  );
  assert.equal(calls, 2);
});


test('automatic finance reads actual fees and default-recipient transfers with GET only',async()=>{
  const calls=[];
  const transfer={object:'transfer',id:'trsf_test_paid1',livemode:false,currency:'THB',created_at:'2026-10-26T01:00:00Z',paid:true,paid_at:'2026-10-27T01:00:00Z',sent:true,deleted:false,amount:100000,fee:2000,fee_vat:140,total_fee:2140,net:97860,recipient:'recp_test_default',bank_account:{brand:'Test Bank',account_number:'do-not-persist'}};
  const gateway=createOmise({secretKey:'skey_test_fake',fetchImpl:async(url,init)=>{
    calls.push(url);assert.equal(init.method,'GET');assert.equal(init.body,undefined);
    if(url.includes('/transfers?'))return json({object:'list',offset:0,total:1,data:[transfer]});
    if(url.includes('/recipients/'))return json({object:'recipient',id:'recp_test_default',livemode:false,default:true});
    if(url.includes('/transfers/'))return json(transfer);
    if(url.includes('/charges/'))return json(charge({status:'successful',paid:true,paid_at:'2026-10-27T01:00:00Z',fee:297,fee_vat:21,net:17682}));
    throw Error('unexpected');
  }});
  const listed=await gateway.finance.listTransfers({from:'1970-01-01T00:00:00Z',to:'2026-10-28T00:00:00Z',offset:0});
  assert.equal(listed.rows[0].deposited,97860);assert.equal(listed.rows[0].fee_vat,140);
  assert.ok(!JSON.stringify(listed).includes('do-not-persist'));
  assert.equal((await gateway.finance.transfer({id:transfer.id})).status,'PAID');
  const fee=await gateway.finance.charge({providerRef:'chrg_test_abc123',internalRef:ref,amount:18000});assert.equal(fee.net,17682);assert.equal(fee.fee+fee.fee_vat,318);
  assert.ok(calls.every(u=>u.startsWith('https://api.omise.co/')));
});

test('automatic finance rejects mixed mode and unverifiable amounts, and ignores third-party recipients',async()=>{
  const transfer={object:'transfer',id:'trsf_test_paid1',livemode:false,currency:'THB',created_at:'2026-10-26T01:00:00Z',paid:true,paid_at:'2026-10-27T01:00:00Z',sent:true,deleted:false,amount:100000,fee:2000,fee_vat:140,net:97860,recipient:'recp_test_other'};
  let override={},isDefault=true;
  const gw=createOmise({secretKey:'skey_test_fake',fetchImpl:async(url)=>url.includes('/recipients/')?json({object:'recipient',id:'recp_test_other',livemode:false,default:isDefault}):url.includes('/charges/')?json(charge({status:'successful',paid:true,paid_at:'2026-10-27T01:00:00Z',...override})):json({...transfer,...override})});
  override={livemode:true};await assert.rejects(gw.finance.transfer({id:transfer.id}),GatewayUnreachable);
  override={net:99999};await assert.rejects(gw.finance.transfer({id:transfer.id}),GatewayUnreachable);
  override={};await assert.rejects(gw.finance.charge({providerRef:'chrg_test_abc123',internalRef:ref,amount:18000}),GatewayUnreachable); // missing fees stay unknown
  const other=createOmise({secretKey:'skey_test_fake',fetchImpl:async(url)=>url.includes('/recipients/')?json({object:'recipient',id:'recp_test_other',livemode:false,default:false}):json(transfer)});
  assert.equal(await other.finance.transfer({id:transfer.id}),null);
});


test('verified non-charge events are acknowledged without treating a transfer as a customer payment',async()=>{
  const calls=[];const gw=createOmise({secretKey:'skey_test_fake',fetchImpl:async(url,init)=>{calls.push(url);assert.equal(init.method,'GET');return json({id:'evnt_test_transfer',livemode:false,key:'transfer.paid',data:{id:'trsf_test_paid'}});}});
  assert.equal(await gw.authenticate(Buffer.from(JSON.stringify({id:'evnt_test_transfer'}))),null);
  assert.deepEqual(calls,['https://api.omise.co/events/evnt_test_transfer']);
});
