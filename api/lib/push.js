import * as webpush from 'web-push';
import { deletePushSubscriptions, loadPushSubscriptions } from './supabase.js';

export function configureWebPush() {
  const publicKey = process.env.VAPID_PUBLIC_KEY;
  const privateKey = process.env.VAPID_PRIVATE_KEY;
  const subject = process.env.VAPID_SUBJECT || 'mailto:hello@badassbakery.com';
  if (!publicKey || !privateKey) {
    throw new Error('Push not configured');
  }
  webpush.setVapidDetails(subject, publicKey, privateKey);
}

export async function sendPushToEmail(email, payload) {
  const subscriptions = await loadPushSubscriptions(email);
  if (!subscriptions.length) return 0;

  let sent = 0;
  const expired = [];
  const body = JSON.stringify(payload);

  for (const sub of subscriptions) {
    try {
      await webpush.sendNotification(sub.subscription, body);
      sent++;
    } catch (error) {
      if (error.statusCode === 410 || error.statusCode === 404) {
        expired.push(sub.id);
      }
    }
  }

  if (expired.length) {
    await deletePushSubscriptions(expired);
  }

  return sent;
}
