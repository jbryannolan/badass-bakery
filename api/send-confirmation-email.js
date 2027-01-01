import { getBearerToken, json, parseOrderId } from './lib/http.js';
import { confirmationHtml, sendResendEmail } from './lib/order-email.js';
import { getUserFromToken, loadOrderById, userIsAdmin } from './lib/supabase.js';

export default async function handler(req, res) {
  if (req.method !== 'POST') {
    return json(res, 405, { error: 'Method not allowed' });
  }

  const token = getBearerToken(req);
  if (!token) {
    return json(res, 401, { error: 'Unauthorized' });
  }

  const orderId = parseOrderId(req.body?.order_id);
  if (!orderId) {
    return json(res, 400, { error: 'order_id required' });
  }

  try {
    const user = await getUserFromToken(token);
    if (!user) {
      return json(res, 401, { error: 'Unauthorized' });
    }
    if (!(await userIsAdmin(token))) {
      return json(res, 403, { error: 'Forbidden' });
    }

    const order = await loadOrderById(orderId);
    if (!order) {
      return json(res, 404, { error: 'Order not found' });
    }

    await sendResendEmail({
      to: order.customer_email,
      subject: 'Your order is confirmed!',
      html: confirmationHtml(order),
    });

    return json(res, 200, { success: true });
  } catch (error) {
    console.error('Confirmation email error:', error);
    return json(res, 500, { error: 'Failed to send confirmation email' });
  }
}
