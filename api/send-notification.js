import { formatPrice, getBearerToken, json, parseOrderId } from './lib/http.js';
import { notifyNewOrder } from './lib/notify-new-order.js';
import { configureWebPush, sendPushToEmail } from './lib/push.js';
import { getUserFromToken, loadOrderById, userIsAdmin } from './lib/supabase.js';

export default async function handler(req, res) {
  if (req.method === 'GET') {
    if (!process.env.VAPID_PUBLIC_KEY) {
      return json(res, 500, { error: 'Push not configured' });
    }
    return json(res, 200, { publicKey: process.env.VAPID_PUBLIC_KEY });
  }

  if (req.method !== 'POST') {
    return json(res, 405, { error: 'Method not allowed' });
  }

  const kind = req.body?.kind || (req.body?.order_id && !getBearerToken(req) ? 'new_order' : null);
  const orderId = parseOrderId(req.body?.order_id);

  try {
    if (kind === 'new_order' || (!kind && orderId && !getBearerToken(req))) {
      if (!orderId) {
        return json(res, 400, { error: 'order_id required' });
      }
      const result = await notifyNewOrder(orderId);
      return json(res, result.status, result.body);
    }

    const token = getBearerToken(req);
    if (!token) {
      return json(res, 401, { error: 'Unauthorized' });
    }

    const user = await getUserFromToken(token);
    if (!user) {
      return json(res, 401, { error: 'Unauthorized' });
    }

    configureWebPush();

    if (kind === 'test') {
      const sent = await sendPushToEmail(user.email, {
        title: 'Test Notification',
        body: 'Push notifications are working!',
        url: '/',
      });
      return json(res, 200, { success: true, sent });
    }

    if (kind === 'order_confirmed') {
      if (!orderId) {
        return json(res, 400, { error: 'order_id required' });
      }
      if (!(await userIsAdmin(token))) {
        return json(res, 403, { error: 'Forbidden' });
      }

      const order = await loadOrderById(orderId);
      if (!order) {
        return json(res, 404, { error: 'Order not found' });
      }

      const sent = await sendPushToEmail(order.customer_email, {
        title: 'Your order is confirmed!',
        body: `Pay ${formatPrice(order.total)} via Venmo @Theresa-Ulrich-5`,
        url: `/?confirmed=${order.id}`,
      });
      return json(res, 200, { success: true, sent });
    }

    return json(res, 400, { error: 'Unsupported notification request' });
  } catch (error) {
    console.error('Notification error:', error);
    return json(res, 500, { error: 'Failed to send notification' });
  }
}
