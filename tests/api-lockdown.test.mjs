import assert from 'node:assert/strict';
import { afterEach, beforeEach, describe, it } from 'node:test';
import sendEmail from '../api/send-email.js';
import sendConfirmationEmail from '../api/send-confirmation-email.js';
import * as webpush from 'web-push';
import sendNotification from '../api/send-notification.js';

const TEST_VAPID_KEYS = webpush.generateVAPIDKeys();

const SUPABASE_URL = 'https://example.supabase.co';
const SERVICE_ROLE_KEY = 'test-service-role-key';
const ANON_KEY = 'test-anon-key';
const RESEND_API_KEY = 'test-resend-key';

const SYNTHETIC_ORDER = {
  id: 42,
  customer_name: 'Test Guest',
  customer_email: 'guest@example.test',
  customer_phone: null,
  requested_date: '2099-03-01',
  fulfillment_type: 'pickup',
  delivery_address: null,
  items: [{ id: 1, name: 'Test Cookie', emoji: 'C', quantity: 1, price: 4.5 }],
  total: 4.5,
  note: null,
  status: 'placed',
  created_at: new Date().toISOString(),
  notified_at: null,
};

function createResponse() {
  return {
    statusCode: 200,
    body: null,
    status(code) {
      this.statusCode = code;
      return this;
    },
    json(payload) {
      this.body = payload;
      return this;
    },
  };
}

function jsonResponse(payload, status = 200) {
  return {
    ok: status >= 200 && status < 300,
    status,
    async text() {
      return JSON.stringify(payload);
    },
  };
}

describe('locked-down bakery notification APIs', () => {
  const originalEnv = { ...process.env };
  const originalFetch = globalThis.fetch;
  let fetchCalls;
  let claimed;

  beforeEach(() => {
    process.env.VITE_SUPABASE_URL = SUPABASE_URL;
    process.env.SUPABASE_SERVICE_ROLE_KEY = SERVICE_ROLE_KEY;
    process.env.VITE_SUPABASE_ANON_KEY = ANON_KEY;
    process.env.RESEND_API_KEY = RESEND_API_KEY;
    process.env.VAPID_PUBLIC_KEY = TEST_VAPID_KEYS.publicKey;
    process.env.VAPID_PRIVATE_KEY = TEST_VAPID_KEYS.privateKey;
    claimed = false;
    fetchCalls = [];

    globalThis.fetch = async (url, options = {}) => {
      fetchCalls.push({ url: String(url), options });
      const href = String(url);

      if (href.includes('/auth/v1/user')) {
        const auth = options.headers?.Authorization || '';
        if (auth === 'Bearer admin-token') {
          return jsonResponse({ id: 'admin-user', email: 'owner@example.test' });
        }
        if (auth === 'Bearer customer-token') {
          return jsonResponse({ id: 'customer-user', email: 'guest@example.test' });
        }
        return jsonResponse({ error: 'invalid' }, 401);
      }

      if (href.includes('/rest/v1/rpc/current_user_is_admin')) {
        const auth = options.headers?.Authorization || '';
        return jsonResponse(auth === 'Bearer admin-token');
      }

      if (href.includes('/rest/v1/rpc/claim_new_order_notification')) {
        if (claimed) return jsonResponse(null);
        claimed = true;
        return jsonResponse({ ...SYNTHETIC_ORDER, notified_at: new Date().toISOString() });
      }

      if (href.includes('/rest/v1/orders?id=eq.42')) {
        return jsonResponse([SYNTHETIC_ORDER]);
      }

      if (href.includes('/rest/v1/settings?key=eq.admin_emails')) {
        return jsonResponse([{ value: ['owner@example.test'] }]);
      }

      if (href.includes('/rest/v1/push_subscriptions')) {
        return jsonResponse([]);
      }

      if (href === 'https://api.resend.com/emails') {
        return jsonResponse({ id: 'email_test' });
      }

      return jsonResponse({ error: `unexpected ${href}` }, 500);
    };
  });

  afterEach(() => {
    process.env = { ...originalEnv };
    globalThis.fetch = originalFetch;
  });

  it('rejects unauthenticated confirmation email and customer/test pushes', async () => {
    const confirmation = createResponse();
    await sendConfirmationEmail({ method: 'POST', headers: {}, body: { order_id: 42 } }, confirmation);
    assert.equal(confirmation.statusCode, 401);

    const customerPush = createResponse();
    await sendNotification({
      method: 'POST',
      headers: {},
      body: { kind: 'order_confirmed', order_id: 42 },
    }, customerPush);
    assert.equal(customerPush.statusCode, 401);

    const testPush = createResponse();
    await sendNotification({
      method: 'POST',
      headers: {},
      body: { kind: 'test' },
    }, testPush);
    assert.equal(testPush.statusCode, 401);
  });

  it('sends a new-order notification once and ignores caller-supplied admin_email', async () => {
    const first = createResponse();
    await sendEmail({
      method: 'POST',
      headers: {},
      body: {
        order_id: 42,
        admin_email: 'attacker@example.test',
        customer_email: 'attacker@example.test',
        items: [],
      },
    }, first);

    assert.equal(first.statusCode, 200);
    assert.equal(first.body.sent, true);

    const resendCalls = fetchCalls.filter((call) => call.url === 'https://api.resend.com/emails');
    const recipients = resendCalls.map((call) => JSON.parse(call.options.body).to[0]);
    assert.deepEqual(recipients, ['guest@example.test', 'owner@example.test']);
    assert.equal(recipients.includes('attacker@example.test'), false);

    const second = createResponse();
    await sendNotification({
      method: 'POST',
      headers: {},
      body: { kind: 'new_order', order_id: 42, admin_email: 'attacker@example.test' },
    }, second);

    assert.equal(second.statusCode, 200);
    assert.equal(second.body.sent, false);
    assert.equal(
      fetchCalls.filter((call) => call.url === 'https://api.resend.com/emails').length,
      2
    );
  });

  it('lets a signed-in user send a test push only after token verification', async () => {
    const res = createResponse();
    await sendNotification({
      method: 'POST',
      headers: { authorization: 'Bearer customer-token' },
      body: { kind: 'test', admin_email: 'owner@example.test' },
    }, res);

    assert.equal(res.statusCode, 200);
    const subscriptionLookups = fetchCalls.filter((call) => call.url.includes('/rest/v1/push_subscriptions'));
    assert.equal(subscriptionLookups.length, 1);
    assert.match(subscriptionLookups[0].url, /guest%40example.test|guest@example.test/);
    assert.equal(subscriptionLookups[0].url.includes('owner'), false);
  });
});
