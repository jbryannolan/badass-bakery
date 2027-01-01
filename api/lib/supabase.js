export function getSupabaseUrl() {
  return (process.env.VITE_SUPABASE_URL || process.env.SUPABASE_URL || '').replace(/\/$/, '');
}

export function getAnonKey() {
  return process.env.VITE_SUPABASE_ANON_KEY || process.env.SUPABASE_ANON_KEY || '';
}

export function getServiceRoleKey() {
  return process.env.SUPABASE_SERVICE_ROLE_KEY || '';
}

async function supabaseFetch(path, { method = 'GET', key, token, body, prefer } = {}) {
  const url = getSupabaseUrl();
  if (!url || !key) {
    throw new Error('Supabase is not configured');
  }

  const headers = {
    apikey: key,
    Authorization: `Bearer ${token || key}`,
    'Content-Type': 'application/json',
  };
  if (prefer) headers.Prefer = prefer;

  const response = await fetch(`${url}${path}`, {
    method,
    headers,
    body: body == null ? undefined : JSON.stringify(body),
  });

  const text = await response.text();
  let payload = null;
  if (text) {
    try {
      payload = JSON.parse(text);
    } catch {
      payload = text;
    }
  }

  return { ok: response.ok, status: response.status, payload };
}

export async function serviceRequest(path, options = {}) {
  return supabaseFetch(path, { ...options, key: getServiceRoleKey() });
}

export async function userRequest(path, token, options = {}) {
  return supabaseFetch(path, { ...options, key: getAnonKey(), token });
}

export async function getUserFromToken(token) {
  if (!token) return null;
  const result = await userRequest('/auth/v1/user', token);
  if (!result.ok || !result.payload?.id || !result.payload?.email) {
    return null;
  }
  return result.payload;
}

export async function userIsAdmin(token) {
  const result = await userRequest('/rest/v1/rpc/current_user_is_admin', token, {
    method: 'POST',
    body: {},
  });
  return result.ok && result.payload === true;
}

export async function loadOrderById(orderId) {
  const result = await serviceRequest(
    `/rest/v1/orders?id=eq.${orderId}&select=*`,
    { prefer: 'return=representation' }
  );
  if (!result.ok) {
    throw new Error('Failed to load order');
  }
  return Array.isArray(result.payload) ? result.payload[0] || null : null;
}

export async function loadAdminEmails() {
  const result = await serviceRequest(
    '/rest/v1/settings?key=eq.admin_emails&select=value'
  );
  if (!result.ok) {
    throw new Error('Failed to load admin emails');
  }
  const value = Array.isArray(result.payload) ? result.payload[0]?.value : null;
  return Array.isArray(value) ? value.map((email) => String(email).trim()).filter(Boolean) : [];
}

export async function claimNewOrderNotification(orderId) {
  const result = await serviceRequest('/rest/v1/rpc/claim_new_order_notification', {
    method: 'POST',
    body: { p_order_id: orderId },
  });
  if (!result.ok) {
    throw new Error('Failed to claim order notification');
  }
  const row = Array.isArray(result.payload) ? result.payload[0] : result.payload;
  if (!row || row.id == null) {
    return null;
  }
  return row;
}

export async function loadPushSubscriptions(email) {
  const result = await serviceRequest(
    `/rest/v1/push_subscriptions?user_email=eq.${encodeURIComponent(email)}&select=*`
  );
  if (!result.ok) {
    throw new Error('Failed to load push subscriptions');
  }
  return Array.isArray(result.payload) ? result.payload : [];
}

export async function deletePushSubscriptions(ids) {
  if (!ids.length) return;
  await serviceRequest(`/rest/v1/push_subscriptions?id=in.(${ids.join(',')})`, {
    method: 'DELETE',
  });
}
