import { escapeHtml, formatPrice } from './http.js';

function itemsRows(order) {
  return (order.items || [])
    .map((item) => {
      const option = item.selectedOption ? ` (${escapeHtml(item.selectedOption)})` : '';
      return `<tr>
        <td style="padding: 8px; border-bottom: 1px solid #eee;">${escapeHtml(item.emoji)} ${escapeHtml(item.name)}${option}</td>
        <td style="padding: 8px; border-bottom: 1px solid #eee; text-align: center;">${escapeHtml(item.quantity)}</td>
        <td style="padding: 8px; border-bottom: 1px solid #eee; text-align: right;">${formatPrice(item.price * item.quantity)}</td>
      </tr>`;
    })
    .join('');
}

function requestedDate(order) {
  return order.requested_date
    ? new Date(`${order.requested_date}T12:00:00`).toLocaleDateString('en-US', {
        weekday: 'long',
        year: 'numeric',
        month: 'long',
        day: 'numeric',
      })
    : 'Not specified';
}

function fulfillmentText(order) {
  if (order.fulfillment_type === 'delivery') {
    return `Delivery to ${escapeHtml(order.delivery_address)}`;
  }
  return 'Pickup';
}

export function newOrderHtml(order, forAdmin) {
  return `
    <div style="font-family: Arial, sans-serif; max-width: 600px; margin: 0 auto; padding: 20px;">
      <div style="background: #1f2937; padding: 20px; border-radius: 8px 8px 0 0;">
        <h1 style="color: #a855f7; margin: 0; font-size: 24px;">Badass Bakery</h1>
      </div>
      <div style="background: #f9fafb; padding: 20px; border: 1px solid #e5e7eb;">
        <h2 style="color: #1f2937; margin-top: 0;">
          ${forAdmin ? `New Order from ${escapeHtml(order.customer_name)}!` : 'Thanks for your order!'}
        </h2>
        ${forAdmin ? `<p><strong>Customer Email:</strong> ${escapeHtml(order.customer_email)}</p>` : ''}
        ${forAdmin && order.customer_phone ? `<p><strong>Phone:</strong> ${escapeHtml(order.customer_phone)}</p>` : ''}
        <p><strong>Requested Date:</strong> ${escapeHtml(requestedDate(order))}</p>
        <p><strong>Fulfillment:</strong> ${fulfillmentText(order)}</p>
        ${order.note ? `<p><strong>Note:</strong> "${escapeHtml(order.note)}"</p>` : ''}
        <table style="width: 100%; border-collapse: collapse; margin: 20px 0;">
          <thead>
            <tr style="background: #e5e7eb;">
              <th style="padding: 8px; text-align: left;">Item</th>
              <th style="padding: 8px; text-align: center;">Qty</th>
              <th style="padding: 8px; text-align: right;">Price</th>
            </tr>
          </thead>
          <tbody>${itemsRows(order)}</tbody>
          <tfoot>
            <tr>
              <td colspan="2" style="padding: 12px 8px; font-weight: bold;">Total</td>
              <td style="padding: 12px 8px; text-align: right; font-weight: bold; color: #a855f7;">${formatPrice(order.total)}</td>
            </tr>
          </tfoot>
        </table>
        ${!forAdmin ? '<p>Theresa will be in touch soon to confirm your order. Thanks for supporting Badass Bakery!</p>' : ''}
      </div>
    </div>
  `;
}

export function confirmationHtml(order) {
  return `
    <div style="font-family: Arial, sans-serif; max-width: 600px; margin: 0 auto; padding: 20px;">
      <div style="background: #1f2937; padding: 20px; border-radius: 8px 8px 0 0;">
        <h1 style="color: #a855f7; margin: 0; font-size: 24px;">Badass Bakery</h1>
      </div>
      <div style="background: #f9fafb; padding: 20px; border: 1px solid #e5e7eb;">
        <h2 style="color: #1f2937; margin-top: 0;">Your order is confirmed!</h2>
        <p style="color: #4b5563;">Hey ${escapeHtml(order.customer_name)}, Theresa confirmed your order and is getting started. Here's a quick summary:</p>
        <table style="width: 100%; border-collapse: collapse; margin: 20px 0;">
          <thead>
            <tr style="background: #e5e7eb;">
              <th style="padding: 8px; text-align: left;">Item</th>
              <th style="padding: 8px; text-align: center;">Qty</th>
              <th style="padding: 8px; text-align: right;">Price</th>
            </tr>
          </thead>
          <tbody>${itemsRows(order)}</tbody>
          <tfoot>
            <tr>
              <td colspan="2" style="padding: 12px 8px; font-weight: bold;">Total</td>
              <td style="padding: 12px 8px; text-align: right; font-weight: bold; color: #a855f7;">${formatPrice(order.total)}</td>
            </tr>
          </tfoot>
        </table>
        <p>Pay ${formatPrice(order.total)} via Venmo @Theresa-Ulrich-5</p>
      </div>
    </div>
  `;
}

export async function sendResendEmail({ to, subject, html }) {
  const apiKey = process.env.RESEND_API_KEY;
  if (!apiKey) {
    throw new Error('Email not configured');
  }

  const response = await fetch('https://api.resend.com/emails', {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${apiKey}`,
    },
    body: JSON.stringify({
      from: 'Badass Bakery <orders@bryannolan.com>',
      to: [to],
      subject,
      html,
    }),
  });

  if (!response.ok) {
    throw new Error('Failed to send email');
  }
}
