import assert from 'node:assert/strict';
import { afterEach, beforeEach, describe, it } from 'node:test';
import handler from '../api/keepalive.js';

const SYNTHETIC_CRON_SECRET = 'test-cron-secret-value';
const SYNTHETIC_SERVICE_ROLE_KEY = 'test-service-role-key';
const SYNTHETIC_SUPABASE_URL = 'https://example.supabase.co';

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

function createRequest({ method = 'GET', authorization } = {}) {
  return {
    method,
    headers: authorization ? { authorization } : {},
  };
}

describe('GET /api/keepalive', () => {
  const originalEnv = { ...process.env };
  const originalFetch = globalThis.fetch;
  let fetchCalls;

  beforeEach(() => {
    process.env.CRON_SECRET = SYNTHETIC_CRON_SECRET;
    process.env.SUPABASE_SERVICE_ROLE_KEY = SYNTHETIC_SERVICE_ROLE_KEY;
    process.env.VITE_SUPABASE_URL = SYNTHETIC_SUPABASE_URL;
    delete process.env.SUPABASE_URL;

    fetchCalls = [];
    globalThis.fetch = async (url, options) => {
      fetchCalls.push({ url, options });
      return {
        ok: true,
        status: 200,
        async json() {
          return [{ counter: 7, updated_at: '2026-12-27T13:00:00.000Z' }];
        },
      };
    };
  });

  afterEach(() => {
    process.env = { ...originalEnv };
    globalThis.fetch = originalFetch;
  });

  it('writes through the Supabase Data API when the cron secret matches', async () => {
    const res = createResponse();

    await handler(
      createRequest({ authorization: `Bearer ${SYNTHETIC_CRON_SECRET}` }),
      res
    );

    assert.equal(res.statusCode, 200);
    assert.deepEqual(res.body, {
      success: true,
      counter: 7,
      updated_at: '2026-12-27T13:00:00.000Z',
    });
    assert.equal(fetchCalls.length, 1);
    assert.equal(
      fetchCalls[0].url,
      `${SYNTHETIC_SUPABASE_URL}/rest/v1/rpc/increment_keepalive`
    );
    assert.equal(fetchCalls[0].options.method, 'POST');
    assert.equal(fetchCalls[0].options.headers.apikey, SYNTHETIC_SERVICE_ROLE_KEY);
    assert.equal(
      fetchCalls[0].options.headers.Authorization,
      `Bearer ${SYNTHETIC_SERVICE_ROLE_KEY}`
    );
    assert.equal(JSON.stringify(res.body).includes(SYNTHETIC_SERVICE_ROLE_KEY), false);
    assert.equal(JSON.stringify(res.body).includes(SYNTHETIC_CRON_SECRET), false);
  });

  it('uses SUPABASE_URL when VITE_SUPABASE_URL is unset', async () => {
    delete process.env.VITE_SUPABASE_URL;
    process.env.SUPABASE_URL = 'https://fallback.supabase.co/';
    const res = createResponse();

    await handler(
      createRequest({ authorization: `Bearer ${SYNTHETIC_CRON_SECRET}` }),
      res
    );

    assert.equal(res.statusCode, 200);
    assert.equal(
      fetchCalls[0].url,
      'https://fallback.supabase.co/rest/v1/rpc/increment_keepalive'
    );
  });

  it('rejects requests with no Authorization header and does not write', async () => {
    const res = createResponse();

    await handler(createRequest(), res);

    assert.equal(res.statusCode, 401);
    assert.deepEqual(res.body, { error: 'Unauthorized' });
    assert.equal(fetchCalls.length, 0);
  });

  it('rejects requests with the wrong secret and does not write', async () => {
    const res = createResponse();

    await handler(createRequest({ authorization: 'Bearer wrong-secret' }), res);

    assert.equal(res.statusCode, 401);
    assert.deepEqual(res.body, { error: 'Unauthorized' });
    assert.equal(fetchCalls.length, 0);
  });

  it('fails closed when CRON_SECRET is missing and does not write', async () => {
    delete process.env.CRON_SECRET;
    const res = createResponse();

    await handler(
      createRequest({ authorization: `Bearer ${SYNTHETIC_CRON_SECRET}` }),
      res
    );

    assert.equal(res.statusCode, 401);
    assert.deepEqual(res.body, { error: 'Unauthorized' });
    assert.equal(fetchCalls.length, 0);
  });

  it('returns an error when the database write fails', async () => {
    globalThis.fetch = async (url, options) => {
      fetchCalls.push({ url, options });
      return {
        ok: false,
        status: 500,
        async json() {
          return { message: 'synthetic database failure' };
        },
      };
    };
    const res = createResponse();

    await handler(
      createRequest({ authorization: `Bearer ${SYNTHETIC_CRON_SECRET}` }),
      res
    );

    assert.equal(res.statusCode, 500);
    assert.deepEqual(res.body, { error: 'Keepalive write failed' });
    assert.equal(fetchCalls.length, 1);
    assert.equal(JSON.stringify(res.body).includes(SYNTHETIC_SERVICE_ROLE_KEY), false);
  });

  it('returns an error when the database write updates no row', async () => {
    globalThis.fetch = async (url, options) => {
      fetchCalls.push({ url, options });
      return {
        ok: true,
        status: 200,
        async json() {
          return [];
        },
      };
    };
    const res = createResponse();

    await handler(
      createRequest({ authorization: `Bearer ${SYNTHETIC_CRON_SECRET}` }),
      res
    );

    assert.equal(res.statusCode, 500);
    assert.deepEqual(res.body, { error: 'Keepalive write failed' });
    assert.equal(fetchCalls.length, 1);
  });

  it('returns an error when the Data API request throws', async () => {
    globalThis.fetch = async () => {
      throw new Error('network down');
    };
    const res = createResponse();

    await handler(
      createRequest({ authorization: `Bearer ${SYNTHETIC_CRON_SECRET}` }),
      res
    );

    assert.equal(res.statusCode, 500);
    assert.deepEqual(res.body, { error: 'Keepalive write failed' });
  });
});
