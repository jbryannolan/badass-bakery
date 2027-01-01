import { json, parseOrderId } from './lib/http.js';
import { notifyNewOrder } from './lib/notify-new-order.js';

export default async function handler(req, res) {
  if (req.method !== 'POST') {
    return json(res, 405, { error: 'Method not allowed' });
  }

  const orderId = parseOrderId(req.body?.order_id);
  if (!orderId) {
    return json(res, 400, { error: 'order_id required' });
  }

  try {
    const result = await notifyNewOrder(orderId);
    return json(res, result.status, result.body);
  } catch (error) {
    console.error('Email error:', error);
    return json(res, 500, { error: 'Failed to send email' });
  }
}
