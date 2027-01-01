import { supabase } from './supabase';

async function authHeaders() {
  const { data: { session } } = await supabase.auth.getSession();
  const headers = { 'Content-Type': 'application/json' };
  if (session?.access_token) {
    headers.Authorization = `Bearer ${session.access_token}`;
  }
  return headers;
}

export const sendOrderEmails = async (orderId) => {
  try {
    const response = await fetch('/api/send-email', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ order_id: orderId }),
    });

    if (!response.ok) {
      throw new Error('Failed to send email');
    }

    console.log('Order emails sent successfully');
  } catch (error) {
    console.error('Failed to send emails:', error);
  }
};

export const sendConfirmationEmail = async (orderId) => {
  try {
    const response = await fetch('/api/send-confirmation-email', {
      method: 'POST',
      headers: await authHeaders(),
      body: JSON.stringify({ order_id: orderId }),
    });
    if (!response.ok) throw new Error('Failed to send confirmation email');
    console.log('Confirmation email sent successfully');
  } catch (error) {
    console.error('Failed to send confirmation email:', error);
  }
};
