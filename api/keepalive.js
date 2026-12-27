import { createHash, timingSafeEqual } from 'node:crypto';

function getSupabaseUrl() {
  return process.env.VITE_SUPABASE_URL || process.env.SUPABASE_URL;
}

function safeEqual(left, right) {
  const leftHash = createHash('sha256').update(String(left)).digest();
  const rightHash = createHash('sha256').update(String(right)).digest();
  return timingSafeEqual(leftHash, rightHash);
}

function isAuthorized(req) {
  const cronSecret = process.env.CRON_SECRET;
  if (!cronSecret) {
    return false;
  }

  const authHeader = req.headers?.authorization || '';
  return safeEqual(authHeader, `Bearer ${cronSecret}`);
}

function firstRow(payload) {
  if (Array.isArray(payload)) {
    return payload[0] || null;
  }
  if (payload && typeof payload === 'object') {
    return payload;
  }
  return null;
}

export default async function handler(req, res) {
  if (!isAuthorized(req)) {
    return res.status(401).json({ error: 'Unauthorized' });
  }

  if (req.method !== 'GET') {
    return res.status(405).json({ error: 'Method not allowed' });
  }

  const supabaseUrl = getSupabaseUrl();
  const serviceRoleKey = process.env.SUPABASE_SERVICE_ROLE_KEY;

  if (!supabaseUrl || !serviceRoleKey) {
    console.error('Keepalive is not configured');
    return res.status(500).json({ error: 'Keepalive not configured' });
  }

  try {
    const response = await fetch(
      `${supabaseUrl.replace(/\/$/, '')}/rest/v1/rpc/increment_keepalive`,
      {
        method: 'POST',
        headers: {
          apikey: serviceRoleKey,
          Authorization: `Bearer ${serviceRoleKey}`,
          'Content-Type': 'application/json',
        },
        body: '{}',
      }
    );

    if (!response.ok) {
      console.error('Keepalive write failed:', response.status);
      return res.status(500).json({ error: 'Keepalive write failed' });
    }

    let payload;
    try {
      payload = await response.json();
    } catch {
      console.error('Keepalive write returned invalid JSON');
      return res.status(500).json({ error: 'Keepalive write failed' });
    }

    const row = firstRow(payload);
    if (!row || row.counter == null || !row.updated_at) {
      console.error('Keepalive write updated no row');
      return res.status(500).json({ error: 'Keepalive write failed' });
    }

    return res.status(200).json({
      success: true,
      counter: row.counter,
      updated_at: row.updated_at,
    });
  } catch {
    console.error('Keepalive error');
    return res.status(500).json({ error: 'Keepalive write failed' });
  }
}
