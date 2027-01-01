import webpush from 'web-push';
import { createClient } from '@supabase/supabase-js';

const supabase = createClient(
  process.env.VITE_SUPABASE_URL || process.env.SUPABASE_URL,
  process.env.SUPABASE_SERVICE_ROLE_KEY
);

async function sendToEmail(adminEmail, payload) {
  const { data: subscriptions, error } = await supabase
    .from('push_subscriptions')
    .select('*')
    .eq('user_email', adminEmail);

  if (error) {
    throw error;
  }

  if (!subscriptions || subscriptions.length === 0) {
    return 0;
  }

  let sent = 0;
  const expired = [];

  for (const sub of subscriptions) {
    try {
      await webpush.sendNotification(sub.subscription, payload);
      sent++;
    } catch (pushError) {
      console.error('Push send error:', pushError.statusCode, pushError.message);
      if (pushError.statusCode === 410 || pushError.statusCode === 404) {
        expired.push(sub.id);
      }
    }
  }

  if (expired.length > 0) {
    await supabase
      .from('push_subscriptions')
      .delete()
      .in('id', expired);
  }

  return sent;
}

async function loadAdminEmails() {
  const { data, error } = await supabase
    .from('settings')
    .select('value')
    .eq('key', 'admin_emails')
    .maybeSingle();

  if (error) {
    throw error;
  }

  return Array.isArray(data?.value) ? data.value.filter(Boolean) : [];
}

export default async function handler(req, res) {
  const VAPID_PUBLIC_KEY = process.env.VAPID_PUBLIC_KEY;
  const VAPID_PRIVATE_KEY = process.env.VAPID_PRIVATE_KEY;
  const VAPID_SUBJECT = process.env.VAPID_SUBJECT || 'mailto:hello@badassbakery.com';

  if (req.method === 'GET') {
    if (!VAPID_PUBLIC_KEY) {
      return res.status(500).json({ error: 'Push not configured' });
    }
    return res.status(200).json({ publicKey: VAPID_PUBLIC_KEY });
  }

  if (req.method !== 'POST') {
    return res.status(405).json({ error: 'Method not allowed' });
  }

  if (!VAPID_PUBLIC_KEY || !VAPID_PRIVATE_KEY) {
    console.error('VAPID keys not configured');
    return res.status(500).json({ error: 'Push not configured' });
  }

  webpush.setVapidDetails(VAPID_SUBJECT, VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY);

  try {
    const { title, body, url, admin_email, notify_admins, order_id } = req.body || {};

    if (notify_admins) {
      const orderId = Number.parseInt(order_id, 10);
      if (!orderId) {
        return res.status(400).json({ error: 'order_id required' });
      }

      const { data: order, error: orderError } = await supabase
        .from('orders')
        .select('id')
        .eq('id', orderId)
        .maybeSingle();

      if (orderError) {
        console.error('Error verifying order for admin notification:', orderError);
        return res.status(500).json({ error: 'Failed to send notification' });
      }

      if (!order) {
        return res.status(404).json({ error: 'Order not found' });
      }

      const adminEmails = await loadAdminEmails();
      const payload = JSON.stringify({
        title: title || 'Badass Bakery',
        body: body || 'You have a new notification',
        url: url || '/',
      });

      let sent = 0;
      for (const email of adminEmails) {
        sent += await sendToEmail(email, payload);
      }

      return res.status(200).json({ success: true, sent });
    }

    if (!admin_email) {
      return res.status(400).json({ error: 'admin_email required' });
    }

    const payload = JSON.stringify({
      title: title || 'Badass Bakery',
      body: body || 'You have a new notification',
      url: url || '/',
    });

    const sent = await sendToEmail(admin_email, payload);
    return res.status(200).json({ success: true, sent });
  } catch (error) {
    console.error('Notification error:', error);
    return res.status(500).json({ error: 'Failed to send notification' });
  }
}
