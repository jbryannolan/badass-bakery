import { supabase } from './supabase';

async function authHeaders() {
  const { data: { session } } = await supabase.auth.getSession();
  const headers = { 'Content-Type': 'application/json' };
  if (session?.access_token) {
    headers.Authorization = `Bearer ${session.access_token}`;
  }
  return headers;
}

export const sendPushNotification = async (payload) => {
  try {
    const needsAuth = payload?.kind === 'test' || payload?.kind === 'order_confirmed';
    const response = await fetch('/api/send-notification', {
      method: 'POST',
      headers: needsAuth ? await authHeaders() : { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload),
    });

    if (!response.ok) {
      throw new Error('Failed to send push notification');
    }

    const data = await response.json();
    console.log(`Push notifications sent: ${data.sent}`);
    return data;
  } catch (error) {
    console.error('Failed to send push notification:', error);
  }
};

export const getVapidPublicKey = async () => {
  try {
    const response = await fetch('/api/send-notification');
    if (!response.ok) return null;
    const data = await response.json();
    return data.publicKey;
  } catch (error) {
    console.error('Failed to get VAPID key:', error);
    return null;
  }
};
