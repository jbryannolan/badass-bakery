import { formatPrice } from './http.js';
import { newOrderHtml, sendResendEmail } from './order-email.js';
import { configureWebPush, sendPushToEmail } from './push.js';
import { claimNewOrderNotification, loadAdminEmails, loadOrderById } from './supabase.js';

export async function notifyNewOrder(orderId) {
  const existing = await loadOrderById(orderId);
  if (!existing) {
    return { status: 404, body: { error: 'Order not found' } };
  }

  const order = await claimNewOrderNotification(orderId);
  if (!order) {
    return { status: 200, body: { success: true, sent: false, reason: 'already_notified_or_expired' } };
  }

  await sendResendEmail({
    to: order.customer_email,
    subject: 'Your Badass Bakery Order Confirmation',
    html: newOrderHtml(order, false),
  });

  const adminEmails = await loadAdminEmails();
  for (const email of adminEmails) {
    await sendResendEmail({
      to: email,
      subject: `New Order from ${order.customer_name}!`,
      html: newOrderHtml(order, true),
    });
  }

  let pushSent = 0;
  try {
    configureWebPush();
    const payload = {
      title: 'New Order!',
      body: `${order.customer_name} - ${formatPrice(order.total)}`,
      url: `/?order=${order.id}`,
    };
    for (const email of adminEmails) {
      pushSent += await sendPushToEmail(email, payload);
    }
  } catch (error) {
    console.error('Admin push after new order failed:', error.message);
  }

  return { status: 200, body: { success: true, sent: true, pushSent } };
}
